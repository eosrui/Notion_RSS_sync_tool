#!/usr/bin/env bash
set -euo pipefail

echo "== Notion RSS Installer (Name → ID, exact-match first) =="

PYTHON_BIN="${PYTHON_BIN:-python3}"
if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  echo "ERROR: python3 not found. Please install Python 3.9+ first."
  exit 1
fi

VENV_DIR=".venv"
if [ ! -d "$VENV_DIR" ]; then
  echo "Creating virtual environment in $VENV_DIR ..."
  "$PYTHON_BIN" -m venv "$VENV_DIR"
fi

# shellcheck disable=SC1091
source "$VENV_DIR/bin/activate"

REQ_FILE="requirements.txt"
if [ ! -f "$REQ_FILE" ]; then
  cat > "$REQ_FILE" << 'EOF'
requests==2.32.3
feedparser==6.0.11
python-dotenv==1.0.1
EOF
fi

echo "Installing dependencies ..."
pip install --upgrade pip >/dev/null
pip install -r "$REQ_FILE" >/dev/null

# Always create run.sh
cat > run.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
source .venv/bin/activate
python rss_to_notion.py
EOF
chmod +x run.sh

ENV_FILE=".env"

gen_run_secret() {
  "$VENV_DIR/bin/python" - <<'PY'
import secrets
print(secrets.token_urlsafe(24))
PY
}

write_env() {
  cat > "$ENV_FILE" << EOF
NOTION_TOKEN=$NOTION_TOKEN
NOTION_VERSION=$NOTION_VERSION
FEEDS_DB_ID=$FEEDS_DB_ID
ARTICLES_DB_ID=$ARTICLES_DB_ID

FEED_URL_PROP=$FEED_URL_PROP
FEED_NAME_PROP=$FEED_NAME_PROP

ART_TITLE_PROP=$ART_TITLE_PROP
ART_URL_PROP=$ART_URL_PROP
ART_SOURCE_PROP=$ART_SOURCE_PROP
ART_AUTHOR_PROP=$ART_AUTHOR_PROP
ART_CATEGORIES_PROP=$ART_CATEGORIES_PROP
ART_PUBLISHED_PROP=$ART_PUBLISHED_PROP
ART_ADDED_PROP=$ART_ADDED_PROP
ART_UID_PROP=$ART_UID_PROP

MAX_ENTRIES_PER_FEED=$MAX_ENTRIES_PER_FEED

RUN_SECRET=$RUN_SECRET
EOF
}

# returns:
#   prints "OK:<db_id>" on success
#   prints "ERR:401" on token invalid
#   prints "ERR:NOTFOUND" if no candidates
#   prints "PICK:<json>" if candidates exist but no exact match
search_db_by_name() {
  NOTION_TOKEN_TMP="$NOTION_TOKEN" NOTION_VERSION_TMP="$NOTION_VERSION" DB_NAME_TMP="$1" \
  "$VENV_DIR/bin/python" - <<'PY'
import os, json, requests, sys

token = os.environ["NOTION_TOKEN_TMP"]
ver = os.environ["NOTION_VERSION_TMP"]
q = os.environ["DB_NAME_TMP"].strip()

headers = {
  "Authorization": f"Bearer {token}",
  "Notion-Version": ver,
  "Content-Type": "application/json",
}

def title_of(db):
    return "".join(t.get("plain_text","") for t in db.get("title", [])).strip()

payload = {"query": q, "page_size": 50, "filter": {"property": "object", "value": "database"}}
r = requests.post("https://api.notion.com/v1/search", headers=headers, json=payload, timeout=30)

if r.status_code == 401:
    print("ERR:401")
    sys.exit(0)

data = r.json()
results = data.get("results", [])

cands = []
ql = q.lower()
for db in results:
    t = title_of(db)
    if not t:
        continue
    tl = t.lower()
    score = 0
    if tl == ql:
        score = 100
    elif ql in tl:
        score = 50
    else:
        continue
    cands.append({"title": t, "id": db["id"], "score": score})

if not cands:
    print("ERR:NOTFOUND")
    sys.exit(0)

# exact match first
exact = [c for c in cands if c["score"] == 100]
if exact:
    print("OK:" + exact[0]["id"])
    sys.exit(0)

# otherwise return top candidates for picking
cands.sort(key=lambda x: (-x["score"], x["title"].lower()))
for c in cands:
    c.pop("score", None)
print("PICK:" + json.dumps(cands[:10]))
PY
}

pick_from_candidates() {
  local json="$1"
  echo "Multiple databases match. Please pick one:"
  CANDS_JSON="$json" "$VENV_DIR/bin/python" - <<'PY'
import os, json
cands = json.loads(os.environ["CANDS_JSON"])
for i, c in enumerate(cands, 1):
    print(f"  [{i}] {c['title']} -> {c['id']}")
PY
  read -r -p "Choose number [default 1]: " idx
  idx="${idx:-1}"
  DB_PICK_IDX="$idx" CANDS_JSON="$json" "$VENV_DIR/bin/python" - <<'PY'
import os, json
cands = json.loads(os.environ["CANDS_JSON"])
try:
    i = int(os.environ.get("DB_PICK_IDX","1")) - 1
except:
    i = 0
i = max(0, min(i, len(cands)-1))
print(cands[i]["id"])
PY
}

connectivity_check() {
  "$VENV_DIR/bin/python" - <<'PY'
import os, requests
from pathlib import Path
from dotenv import load_dotenv

load_dotenv(dotenv_path=Path(".env"), override=True)

token = os.environ["NOTION_TOKEN"]
ver = os.getenv("NOTION_VERSION", "2022-06-28")
feeds = os.environ["FEEDS_DB_ID"].replace("-", "")
arts  = os.environ["ARTICLES_DB_ID"].replace("-", "")

headers = {"Authorization": f"Bearer {token}", "Notion-Version": ver}

def check_db(dbid, name):
    r = requests.get(f"https://api.notion.com/v1/databases/{dbid}", headers=headers, timeout=30)
    print(name, r.status_code)
    if r.status_code != 200:
        print(r.text[:400])
        raise SystemExit(r.status_code)

check_db(feeds, "FEEDS_DB")
check_db(arts,  "ARTICLES_DB")
print("OK")
PY
}

# Defaults
NOTION_VERSION_DEFAULT="2022-06-28"
FEED_URL_PROP_DEFAULT="xmlUrl"
FEED_NAME_PROP_DEFAULT="Name"

ART_TITLE_PROP_DEFAULT="Title"
ART_URL_PROP_DEFAULT="URL"
ART_SOURCE_PROP_DEFAULT="Source"
ART_AUTHOR_PROP_DEFAULT="Author"
ART_CATEGORIES_PROP_DEFAULT="Categories"
ART_PUBLISHED_PROP_DEFAULT="Published"
ART_ADDED_PROP_DEFAULT="Added"
ART_UID_PROP_DEFAULT="UID"

MAX_ENTRIES_PER_FEED_DEFAULT="50"

echo ""
echo "No manual .env editing."
echo "Make sure both databases are shared with your integration:"
echo "  DB page → ... → Add connections → select your integration"
echo ""

while true; do
  read -r -p "NOTION_TOKEN (Internal Integration Token): " NOTION_TOKEN
  read -r -p "NOTION_VERSION [default ${NOTION_VERSION_DEFAULT}]: " NOTION_VERSION
  NOTION_VERSION="${NOTION_VERSION:-$NOTION_VERSION_DEFAULT}"

  read -r -p "Feeds database NAME (exact title recommended): " FEEDS_DB_NAME
  read -r -p "Articles database NAME (exact title recommended): " ARTICLES_DB_NAME

  # Optional overrides (advanced; most press Enter)
  read -r -p "FEED_URL_PROP [default ${FEED_URL_PROP_DEFAULT}]: " FEED_URL_PROP
  FEED_URL_PROP="${FEED_URL_PROP:-$FEED_URL_PROP_DEFAULT}"
  read -r -p "FEED_NAME_PROP [default ${FEED_NAME_PROP_DEFAULT}]: " FEED_NAME_PROP
  FEED_NAME_PROP="${FEED_NAME_PROP:-$FEED_NAME_PROP_DEFAULT}"

  read -r -p "ART_URL_PROP [default ${ART_URL_PROP_DEFAULT}]: " ART_URL_PROP
  ART_URL_PROP="${ART_URL_PROP:-$ART_URL_PROP_DEFAULT}"

  ART_TITLE_PROP="$ART_TITLE_PROP_DEFAULT"
  ART_SOURCE_PROP="$ART_SOURCE_PROP_DEFAULT"
  ART_AUTHOR_PROP="$ART_AUTHOR_PROP_DEFAULT"
  ART_CATEGORIES_PROP="$ART_CATEGORIES_PROP_DEFAULT"
  ART_PUBLISHED_PROP="$ART_PUBLISHED_PROP_DEFAULT"
  ART_ADDED_PROP="$ART_ADDED_PROP_DEFAULT"
  ART_UID_PROP="$ART_UID_PROP_DEFAULT"

  read -r -p "MAX_ENTRIES_PER_FEED [default ${MAX_ENTRIES_PER_FEED_DEFAULT}]: " MAX_ENTRIES_PER_FEED
  MAX_ENTRIES_PER_FEED="${MAX_ENTRIES_PER_FEED:-$MAX_ENTRIES_PER_FEED_DEFAULT}"

  RUN_SECRET="$(gen_run_secret)"

  echo ""
  echo "Searching Feeds DB by name..."
  res="$(search_db_by_name "$FEEDS_DB_NAME")"
  if [[ "$res" == "ERR:401" ]]; then
    echo "❌ Token invalid (401). Paste the Internal Integration Token and try again."
    continue
  elif [[ "$res" == "ERR:NOTFOUND" ]]; then
    echo "❌ Feeds DB not found: \"$FEEDS_DB_NAME\""
    echo "   Fix: share that DB with the integration (DB → ... → Add connections)."
    continue
  elif [[ "$res" == OK:* ]]; then
    FEEDS_DB_ID="${res#OK:}"
    echo "✅ Feeds DB matched exactly."
  elif [[ "$res" == PICK:* ]]; then
    FEEDS_DB_ID="$(pick_from_candidates "${res#PICK:}")"
  fi

  echo ""
  echo "Searching Articles DB by name..."
  res2="$(search_db_by_name "$ARTICLES_DB_NAME")"
  if [[ "$res2" == "ERR:NOTFOUND" ]]; then
    echo "❌ Articles DB not found: \"$ARTICLES_DB_NAME\""
    echo "   Fix: share that DB with the integration (DB → ... → Add connections)."
    continue
  elif [[ "$res2" == OK:* ]]; then
    ARTICLES_DB_ID="${res2#OK:}"
    echo "✅ Articles DB matched exactly."
  elif [[ "$res2" == PICK:* ]]; then
    ARTICLES_DB_ID="$(pick_from_candidates "${res2#PICK:}")"
  fi

  write_env

  echo ""
  echo "Running Notion connectivity check..."
  set +e
  connectivity_check
  rc=$?
  set -e

  if [ "$rc" -eq 0 ]; then
    echo ""
    echo "✅ Install complete."
    echo "Run updates with: ./run.sh"
    break
  fi

  echo ""
  if [ "$rc" -eq 401 ]; then
    echo "❌ Token invalid (401). Re-run and paste correct Internal Integration Token."
  elif [ "$rc" -eq 404 ]; then
    echo "❌ Database not found (404). Make sure DBs are shared with integration."
  else
    echo "❌ Connectivity check failed (code=$rc). Try again."
  fi
done
