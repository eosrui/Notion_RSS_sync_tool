# 📡 RSS → Notion Automation

A zero-config RSS to Notion pipeline with automatic database discovery.

This tool:

-   Pulls RSS / Atom feeds from a Notion database
-   Fetches latest entries
-   Extracts title, URL, source, author, categories, and dates
-   Avoids duplicates using stable UID hashing
-   Writes clean structured records into a Notion Articles database
-   Requires **no manual `.env` editing**

------------------------------------------------------------------------

## ✨ Features

-   🔍 Auto-detect Notion databases by **name** (no manual DB ID copy)
-   🔁 Idempotent sync (no duplicate entries)
-   🏷 Author & Categories extraction
-   📅 Published / Added date support
-   🧠 Smart schema detection (URL column can be URL or Text)
-   🛠 One-command installer

------------------------------------------------------------------------

## 🗂 Required Notion Setup

You need two Notion databases:

### 1️⃣ Feeds Database

| Column | Type  |
|--------|-------|
| Name   | Title |
| xmlUrl | URL   |

Each row = one RSS feed.

------------------------------------------------------------------------

### 2️⃣ Articles Database

Recommended schema:

| Column     | Type         |
|------------|--------------|
| Title      | Title        |
| URL        | URL          |
| Source     | Text         |
| Author     | Text         |
| Categories | Multi-select |
| Published  | Date         |
| Added      | Date         |
| UID        | Text         |


Important:

> Both databases must be shared with your Notion integration.

In Notion:

Database → ... → Add connections → Select your integration

------------------------------------------------------------------------

## 🚀 Installation

Clone the repo:

``` bash
git clone https://github.com/eosrui/Notion_RSS_sync_tool.git
cd Notion_RSS_sync_tool
```

Run the installer:

``` bash
chmod +x install.sh
./install.sh
```

You will be prompted for:

-   NOTION_TOKEN (Internal Integration Token)
-   Feeds database name
-   Articles database name

No manual `.env` editing required.

------------------------------------------------------------------------

## 🔄 Running Sync

After installation:

``` bash
./run.sh
```

This will:

1.  Pull all feeds
2.  Parse latest entries
3.  Write new articles into Notion
4.  Skip duplicates

------------------------------------------------------------------------

## 🔐 Security

This repository does **not** store credentials.

Never commit:

    .env
    .venv/
    run.log

If your token was exposed, regenerate it in:

Notion → Settings → Integrations

------------------------------------------------------------------------

## 🧠 How It Works

-   Uses Notion API v1
-   Uses `feedparser` for RSS parsing
-   Generates deterministic UID per entry (SHA256)
-   Checks UID existence before writing
-   Supports pagination for large databases

------------------------------------------------------------------------

## 🛠 Optional Debug Mode

To inspect feed parsing:

``` bash
DEBUG=1 ./run.sh
```

------------------------------------------------------------------------

## 📦 Roadmap Ideas

-   Automatic scheduled sync (cron / launchd)
-   GitHub Actions cloud sync
-   HTML fallback scraping for richer metadata
-   OPML import support
-   CLI packaging

------------------------------------------------------------------------

## 📄 License

MIT
