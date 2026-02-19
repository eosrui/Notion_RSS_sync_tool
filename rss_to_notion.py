import os
import hashlib
import datetime as dt
from urllib.parse import urlparse

import requests
import feedparser
from dotenv import load_dotenv

# Always override env vars with .env (avoids "export" conflicts)
load_dotenv(override=True)

# ----------------------------
# Env / Config
# ----------------------------
NOTION_TOKEN = os.environ["NOTION_TOKEN"]
NOTION_VERSION = os.getenv("NOTION_VERSION", "2022-06-28")

FEEDS_DB_ID = os.environ["FEEDS_DB_ID"]
ARTICLES_DB_ID = os.environ["ARTICLES_DB_ID"]

# Feeds DB properties
FEED_URL_PROP = os.getenv("FEED_URL_PROP", "xmlUrl")   # URL type preferred
FEED_NAME_PROP = os.getenv("FEED_NAME_PROP", "Name")   # Title column

# Articles DB properties
ART_TITLE_PROP = os.getenv("ART_TITLE_PROP", "Title")              # Title
ART_URL_PROP = os.getenv("ART_URL_PROP", "URL")                    # URL or Text
ART_SOURCE_PROP = os.getenv("ART_SOURCE_PROP", "Source")           # Text
ART_AUTHOR_PROP = os.getenv("ART_AUTHOR_PROP", "Author")           # Text
ART_CATEGORIES_PROP = os.getenv("ART_CATEGORIES_PROP", "Categories")  # Multi-select (recommended)
ART_PUBLISHED_PROP = os.getenv("ART_PUBLISHED_PROP", "Published")  # Date
ART_ADDED_PROP = os.getenv("ART_ADDED_PROP", "Added")              # Date
ART_UID_PROP = os.getenv("ART_UID_PROP", "UID")                    # Text (rich_text)

# Behavior
MAX_ENTRIES_PER_FEED = int(os.getenv("MAX_ENTRIES_PER_FEED", "50"))

HEADERS = {
    "Authorization": f"Bearer {NOTION_TOKEN}",
    "Notion-Version": NOTION_VERSION,
    "Content-Type": "application/json",
}

UA_HEADERS = {"User-Agent": "Mozilla/5.0"}

# ----------------------------
# Helpers
# ----------------------------
def norm_id(x: str) -> str:
    """Notion API accepts IDs without hyphens reliably."""
    return x.replace("-", "").strip()

def notion_get(url: str) -> dict:
    r = requests.get(url, headers=HEADERS, timeout=30)
    if not r.ok:
        raise RuntimeError(f"Notion API error {r.status_code}: {r.text}")
    return r.json()

def notion_post(url: str, payload: dict) -> dict:
    r = requests.post(url, headers=HEADERS, json=payload, timeout=30)
    if not r.ok:
        raise RuntimeError(f"Notion API error {r.status_code}: {r.text}")
    return r.json()

def get_database(db_id: str) -> dict:
    return notion_get(f"https://api.notion.com/v1/databases/{norm_id(db_id)}")

def query_database_all(db_id: str, filter_obj: dict | None = None, page_size: int = 100) -> list[dict]:
    url = f"https://api.notion.com/v1/databases/{norm_id(db_id)}/query"
    results = []
    cursor = None
    while True:
        payload = {"page_size": page_size}
        if filter_obj:
            payload["filter"] = filter_obj
        if cursor:
            payload["start_cursor"] = cursor
        data = notion_post(url, payload)
        results.extend(data.get("results", []))
        if not data.get("has_more"):
            break
        cursor = data.get("next_cursor")
    return results

def create_page_in_db(db_id: str, properties: dict) -> dict:
    payload = {"parent": {"database_id": norm_id(db_id)}, "properties": properties}
    return notion_post("https://api.notion.com/v1/pages", payload)

def get_prop_text(page: dict, prop_name: str) -> str | None:
    prop = page.get("properties", {}).get(prop_name)
    if not prop:
        return None
    t = prop.get("type")
    if t == "title":
        parts = prop.get("title", [])
        return "".join(p.get("plain_text", "") for p in parts).strip() or None
    if t == "rich_text":
        parts = prop.get("rich_text", [])
        return "".join(p.get("plain_text", "") for p in parts).strip() or None
    if t == "url":
        return (prop.get("url") or "").strip() or None
    if t == "select":
        sel = prop.get("select")
        return sel.get("name") if sel else None
    return None

def source_name_fallback(url: str) -> str:
    host = urlparse(url).netloc.replace("www.", "")
    return host or "Unknown"

def iso_today() -> str:
    return dt.date.today().isoformat()

def entry_date_iso(entry: dict) -> str | None:
    st = entry.get("published_parsed") or entry.get("updated_parsed")
    if not st:
        return None
    return dt.datetime(*st[:6]).date().isoformat()

def uid_for_entry(feed_url: str, entry: dict) -> str:
    raw = entry.get("id") or entry.get("guid") or entry.get("link") or (entry.get("title", "") + feed_url)
    return hashlib.sha256(str(raw).encode("utf-8")).hexdigest()

def extract_author(entry) -> str | None:
    a = entry.get("author") or getattr(entry, "author", None)
    if a:
        s = str(a).strip()
        return s or None

    authors = entry.get("authors") or getattr(entry, "authors", None)
    if authors and isinstance(authors, list):
        first = authors[0]
        if isinstance(first, dict):
            name = first.get("name")
            if name:
                s = str(name).strip()
                return s or None

    dc = entry.get("dc_creator") or entry.get("creator")
    if dc:
        s = str(dc).strip()
        return s or None

    return None

def extract_categories(entry) -> list[str]:
    out = []

    tags = entry.get("tags") or getattr(entry, "tags", None)
    if tags and isinstance(tags, list):
        for t in tags:
            if isinstance(t, dict):
                v = t.get("term") or t.get("label")
                if v:
                    out.append(str(v).strip())
            else:
                out.append(str(t).strip())

    cat = entry.get("category")
    if cat:
        out.append(str(cat).strip())

    cats = entry.get("categories")
    if cats:
        if isinstance(cats, list):
            out.extend([str(x).strip() for x in cats])
        else:
            out.append(str(cats).strip())

    # dedupe + drop empty
    clean, seen = [], set()
    for c in out:
        if c and c not in seen:
            seen.add(c)
            clean.append(c)
    return clean

def uid_exists(uid: str) -> bool:
    filt = {"property": ART_UID_PROP, "rich_text": {"equals": uid}}
    res = query_database_all(ARTICLES_DB_ID, filter_obj=filt, page_size=1)
    return len(res) > 0

def detect_articles_url_prop_type() -> str:
    """Return 'url' or 'rich_text' based on Articles DB schema."""
    db = get_database(ARTICLES_DB_ID)
    props = db.get("properties", {})
    if ART_URL_PROP not in props:
        raise RuntimeError(f"Articles DB missing property '{ART_URL_PROP}'")
    t = props[ART_URL_PROP].get("type")
    if t not in ("url", "rich_text"):
        raise RuntimeError(f"Articles '{ART_URL_PROP}' must be URL or Text (rich_text), got {t}")
    return t

def build_url_prop(url: str, url_type: str) -> dict:
    if url_type == "url":
        return {"url": url}
    return {"rich_text": [{"text": {"content": url}}]}

def build_rich_text(text: str, max_len: int = 2000) -> dict:
    text = (text or "").strip()
    if not text:
        return {"rich_text": []}
    return {"rich_text": [{"text": {"content": text[:max_len]}}]}

def build_multi_select(values: list[str], max_items: int = 50) -> dict:
    # Notion multi_select item name has practical limits; keep it sane
    items = [{"name": v[:100]} for v in values[:max_items] if v.strip()]
    return {"multi_select": items}

# ----------------------------
# Main
# ----------------------------
def main():
    # 1) Detect schema for URL column
    url_type = detect_articles_url_prop_type()

    # 2) Load feeds from Feeds DB
    feed_pages = query_database_all(FEEDS_DB_ID, page_size=100)
    feeds: list[tuple[str, str]] = []

    for p in feed_pages:
        feed_url = get_prop_text(p, FEED_URL_PROP)
        name = get_prop_text(p, FEED_NAME_PROP)
        if feed_url:
            feeds.append((name or source_name_fallback(feed_url), feed_url))

    print(f"Loaded feeds: {len(feeds)}")

    new_count = 0
    bozo_count = 0

    # 3) Pull + write entries
    for source_name, feed_url in feeds:
        fp = feedparser.parse(feed_url, request_headers=UA_HEADERS)
        if getattr(fp, "bozo", False):
            bozo_count += 1
            # keep warning short
            print(f"[WARN] bozo feed: {source_name} {feed_url}")

        entries = fp.entries or []
        for entry in entries[:MAX_ENTRIES_PER_FEED]:
            link = entry.get("link")
            title = (entry.get("title") or "").strip()

            if not link or not title:
                continue

            uid = uid_for_entry(feed_url, entry)
            if uid_exists(uid):
                continue

            published = entry_date_iso(entry)
            added = iso_today()
            author = extract_author(entry)
            categories = extract_categories(entry)

            props = {
                ART_TITLE_PROP: {"title": [{"text": {"content": title[:200]}}]},
                ART_URL_PROP: build_url_prop(link, url_type),
                ART_SOURCE_PROP: build_rich_text(source_name, max_len=200),
                ART_ADDED_PROP: {"date": {"start": added}},
                ART_UID_PROP: build_rich_text(uid, max_len=128),
            }

            # Optional fields (only set if present / column exists)
            if published:
                props[ART_PUBLISHED_PROP] = {"date": {"start": published}}

            if author:
                props[ART_AUTHOR_PROP] = build_rich_text(author, max_len=200)

            if categories:
                # Recommended: Categories column is multi_select
                # If your Categories column is Text, change this line to build_rich_text(", ".join(categories))
                props[ART_CATEGORIES_PROP] = build_multi_select(categories, max_items=50)

            create_page_in_db(ARTICLES_DB_ID, props)
            new_count += 1

    print(f"New articles added: {new_count}")
    if bozo_count:
        print(f"Bozo feeds: {bozo_count}")

if __name__ == "__main__":
    main()
