"""Repair explicit persona allowlists that already permit State of Me status.

Run against the AstrBot database on its host. This does not change data grants.
Without --apply this command only reports the personas needing repair.
"""
import argparse
import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path


def enable_history(tools):
    if isinstance(tools, list) and 'get_my_status' in tools and 'get_usage_history' not in tools:
        return [*tools, 'get_usage_history']
    return tools


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--database', required=True, type=Path)
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    path = args.database.resolve(strict=True)
    with sqlite3.connect(path.as_uri() + '?mode=rw', uri=True) as db:
        if args.apply:
            backup = path.with_name(path.name + '.before-history-tool-' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ') + '.bak')
            with sqlite3.connect(backup) as saved:
                db.backup(saved)
            print('Database backup:', backup)
            db.execute('BEGIN IMMEDIATE')
        for persona, raw in db.execute('SELECT persona_id,tools FROM personas').fetchall():
            tools = json.loads(raw) if raw is not None else None
            updated = enable_history(tools)
            if updated != tools:
                print('Enable history tool:', persona)
                if args.apply:
                    db.execute('UPDATE personas SET tools=? WHERE persona_id=? AND tools=?', (json.dumps(updated), persona, raw))
        db.commit()
    if args.apply:
        print('Restart or reload AstrBot to refresh cached personas.')


if __name__ == '__main__':
    main()
