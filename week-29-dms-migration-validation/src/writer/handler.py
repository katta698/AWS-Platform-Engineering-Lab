# -*- coding: utf-8 -*-
"""Seed the MySQL source, then keep writing while DMS migrates.

    {"action": "seed"}
    {"action": "churn", "rows": 2000}
    {"action": "failures"}     reads the target's validation table

The seed rows are deliberately awkward. Every value here is legal MySQL and
has no exact PostgreSQL equivalent, which is the point: the task will report
them migrated either way.

  BIGINT UNSIGNED   MySQL tops out at 18446744073709551615.
                    PostgreSQL bigint stops at 9223372036854775807.
  TINYINT(1)        MySQL stores 2 happily. A PostgreSQL boolean cannot.
  DOUBLE            Binary floating point, so the decimal digits a client
                    prints are already a rendering, not the stored value.
  DECIMAL(18,6)     Exact in both, but only if the mapping keeps the scale.
"""
import json
import os
import time

import pymysql
import pg8000.dbapi

DDL = """
CREATE TABLE IF NOT EXISTS orders (
    id              BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    big_unsigned    BIGINT UNSIGNED NOT NULL,
    flag            TINYINT(1) NOT NULL,
    approx          DOUBLE NOT NULL,
    exact_amount    DECIMAL(18,6) NOT NULL,
    note            VARCHAR(64) NOT NULL,
    written_at      DATETIME(6) NOT NULL
)
"""

# Values chosen to sit on the edges of the mapping, not in the middle of it.
SEED = [
    (18446744073709551615, 1, 0.1101060360000000, "12345678901234.567890", "max unsigned"),
    (9223372036854775807,  2, 0.1101060440000000, "0.000001",              "tinyint holds 2"),
    (1,                    0, 1e-308,             "-12345678901234.567890", "denormal-ish double"),
    (42,                   1, 0.30000000000000004, "99999999999.999999",   "0.1+0.2"),
]


def connect():
    return pymysql.connect(
        host=os.environ["DB_HOST"],
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASS"],
        database=os.environ["DB_NAME"],
        connect_timeout=10,
        ssl={"ssl": {}},
        autocommit=False,
    )


def target_connect():
    """pg8000 rather than psycopg2: pure Python, so no platform wheel to match."""
    return pg8000.dbapi.connect(
        host=os.environ["TARGET_HOST"],
        database=os.environ["DB_NAME"],
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASS"],
        ssl_context=True,
        timeout=10,
    )


def read_failures():
    """What validation wrote on the target, which is the week's evidence.

    DMS creates awsdms_control.awsdms_validation_failures_v1 only once a row
    actually fails, so a missing table means zero mismatches -- a result, not
    an error.
    """
    conn = target_connect()
    try:
        cur = conn.cursor()
        cur.execute("SELECT count(*) FROM information_schema.tables"
                    " WHERE table_name LIKE 'awsdms_validation_failures%'")
        if not cur.fetchone()[0]:
            return {"validation_table": "absent", "failures": [], "count": 0}

        # Take the schema from the catalogue rather than assuming
        # awsdms_control: the control-table schema is a task setting, and
        # guessing it turns "no mismatches" into a crash.
        cur.execute("SELECT table_schema, table_name"
                    " FROM information_schema.tables"
                    " WHERE table_name LIKE 'awsdms_validation_failures%'"
                    " ORDER BY table_name DESC LIMIT 1")
        schema, tbl = cur.fetchone()
        cur.execute('SELECT "TABLE_NAME","FAILURE_TYPE","KEY","DETAILS"'
                    ' FROM %s.%s LIMIT 50' % (schema, tbl))
        rows = [{"table": r[0], "type": r[1], "key": str(r[2]),
                 "details": str(r[3])[:400]} for r in cur.fetchall()]
        cur.execute("SELECT count(*) FROM %s.%s" % (schema, tbl))
        total = cur.fetchone()[0]
        return {"validation_table": tbl, "failures": rows, "count": total}
    finally:
        conn.close()


def count_target_rows():
    conn = target_connect()
    try:
        cur = conn.cursor()
        cur.execute("SELECT count(*) FROM shop.orders")
        return cur.fetchone()[0]
    except Exception:
        return None
    finally:
        conn.close()


def handler(event, context):
    action = event.get("action", "seed")
    t0 = time.time()

    if action == "failures":
        out = read_failures()
        out["rows_in_target"] = count_target_rows()
        out["seconds"] = round(time.time() - t0, 1)
        return out

    conn = connect()
    try:
        with conn.cursor() as cur:
            cur.execute(DDL)
            conn.commit()

            if action == "seed":
                for big, flag, approx, exact, note in SEED:
                    cur.execute(
                        "INSERT INTO orders (big_unsigned, flag, approx,"
                        " exact_amount, note, written_at) VALUES"
                        " (%s,%s,%s,%s,%s,NOW(6))",
                        (big, flag, approx, exact, note))
                conn.commit()

            elif action == "churn":
                # Rows written DURING the full load. A cutover decision rests
                # on these arriving, and nothing in the task status says
                # whether they did.
                rows = int(event.get("rows", 2000))
                batch = 200
                for start in range(0, rows, batch):
                    n = min(batch, rows - start)
                    cur.executemany(
                        "INSERT INTO orders (big_unsigned, flag, approx,"
                        " exact_amount, note, written_at) VALUES"
                        " (%s,%s,%s,%s,%s,NOW(6))",
                        [(7, 1, 0.1 + 0.2, "1.000001", "churn") for _ in range(n)])
                    conn.commit()

            cur.execute("SELECT count(*) FROM orders")
            total = cur.fetchone()[0]
    finally:
        conn.close()

    return {"action": action, "rows_in_source": total,
            "seconds": round(time.time() - t0, 1)}
