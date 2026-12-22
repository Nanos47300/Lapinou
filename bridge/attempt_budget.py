"""Persistent atomic repair attempt budget."""

import sqlite3
import re
from contextlib import closing
from pathlib import Path

import workspace

MAX_ATTEMPTS = 3

DATABASE = workspace.ROOT / "repair_attempts_v2.sqlite3"


def connect(database):

    database = Path(database)
    database.parent.mkdir(parents=True, exist_ok=True)

    connection = sqlite3.connect(
        str(database),
        timeout=30,
        isolation_level=None
    )

    connection.execute("PRAGMA busy_timeout = 30000")
    connection.execute("PRAGMA synchronous = FULL")

    connection.execute("""
        CREATE TABLE IF NOT EXISTS attempts (
            mission_id TEXT PRIMARY KEY,
            specification_sha256 TEXT NOT NULL,
            used INTEGER NOT NULL
                CHECK (used BETWEEN 0 AND 3)
        )
    """)

    return connection


def reserve(mission_id, digest, database=None):

    if not re.fullmatch(r"TEST-[0-9]+", mission_id):
        raise ValueError("Invalid mission identifier")

    if not re.fullmatch(r"[a-f0-9]{64}", digest):
        raise ValueError("Invalid specification digest")

    database = DATABASE if database is None else database

    with closing(connect(database)) as connection:

        connection.execute("BEGIN IMMEDIATE")

        try:

            connection.execute("""
                INSERT OR IGNORE INTO attempts
                VALUES (?, ?, 0)
            """, (mission_id, digest))

            stored_digest, used = connection.execute("""
                SELECT specification_sha256, used
                FROM attempts
                WHERE mission_id = ?
            """, (mission_id,)).fetchone()

            if stored_digest != digest:
                raise RuntimeError(
                    "Specification integrity failure"
                )

            if used >= MAX_ATTEMPTS:
                connection.execute("COMMIT")
                return None

            number = used + 1

            connection.execute("""
                UPDATE attempts SET used = ?
                WHERE mission_id = ?
            """, (number, mission_id))

            connection.execute("COMMIT")

            return number

        except Exception:

            if connection.in_transaction:
                connection.execute("ROLLBACK")

            raise


def remaining(mission_id, database=None):

    database = DATABASE if database is None else database

    with closing(connect(database)) as connection:

        row = connection.execute("""
            SELECT used FROM attempts
            WHERE mission_id = ?
        """, (mission_id,)).fetchone()

    return MAX_ATTEMPTS - (row[0] if row else 0)
