#!/usr/bin/env python3
"""Run a command against a throwaway Postgres that holds the real migrations.

    tools/astra/localdb.py check                 apply migrations and run the SQL tests
    tools/astra/localdb.py run COMMAND...        also serve /auth and /rest on 127.0.0.1:54324

Everything listens on 127.0.0.1 and is deleted afterwards. It never reads a real
configuration, and nothing here can reach a hosted project.
"""
import base64
import hashlib
import hmac
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs, urlsplit
import uuid

ROOT = Path(__file__).resolve().parents[2]
BIN = Path("/opt/homebrew/opt/postgresql@17/bin")
POSTGREST = "/opt/homebrew/bin/postgrest"
DB, REST, API = 54322, 54323, 54324
SECRET = secrets.token_hex(32)  # Signs test tokens for this run only.
KEY = "local-simulator-only"


def free(port):
    with socket.socket() as probe:
        probe.settimeout(0.3)
        return probe.connect_ex(("127.0.0.1", port)) != 0


def until(ready, what, seconds=20):
    end = time.monotonic() + seconds
    while not ready():
        if time.monotonic() > end:
            raise SystemExit(f"{what} did not start")
        time.sleep(0.05)


def psql(*args, sql=None, quiet=True):
    command = [str(BIN/"psql"), "-X", "-h", "127.0.0.1", "-p", str(DB), "-U", "postgres", "-d", "postgres",
               "-v", "ON_ERROR_STOP=1", *(["-q"] if quiet else []), *args]
    return subprocess.run(command, input=sql, text=True, capture_output=True)


def value(sql):
    """One value. Pass only text built from UUIDs and fixed strings."""
    out = psql("-At", "-c", sql)
    if out.returncode:
        raise RuntimeError(out.stderr)
    return out.stdout.strip()


# The coach website shares this database and creates its own tables. These names are
# the app migrations that each group of coach files must come before.
COACH = ROOT.parent/"AtlasCoach/supabase/migrations"
COACH_BEFORE = {
    "20260416010000": ["001_coach_schema.sql", "002_coach_code.sql", "003_coach_read_policies.sql", "004_push_tokens.sql"],
    "20260702030000": ["008_profiles_rls_lockdown.sql", "009_friend_activity_notify_prefs.sql"],
}


def migrations():
    if not COACH.is_dir():
        raise SystemExit("The coach tables come from ../AtlasCoach, which is missing")
    for file in sorted((ROOT/"supabase/migrations").glob("*.sql")):
        yield from (COACH/name for name in COACH_BEFORE.get(file.name.split("_")[0], []))
        yield file


class Database:
    skipped = []

    def __enter__(self):
        for port in (DB, REST):
            if not free(port):
                raise SystemExit(f"Port {port} is in use")
        self.folder = Path(tempfile.mkdtemp(prefix="atlas-localdb-"))
        self.log = self.folder/"server.log"
        subprocess.run([BIN/"initdb", "-D", self.folder/"data", "-U", "postgres", "-A", "trust", "--no-sync",
                        "-E", "UTF8", "--locale=C"], check=True, capture_output=True)
        self.server = subprocess.Popen(
            [BIN/"postgres", "-D", self.folder/"data", "-h", "127.0.0.1", "-p", str(DB), "-k", "", "-F",
             "-c", "timezone=UTC", "-c", "wal_level=logical", "-c", "log_min_messages=warning"],
            stdout=self.log.open("w"), stderr=subprocess.STDOUT)
        until(lambda: psql("-c", "select 1").returncode == 0, "Postgres")
        try:
            self.migrate()
        except BaseException:
            self.__exit__()
            raise
        return self

    def migrate(self):
        self.apply(ROOT/"tools/astra/localdb.sql")
        for file in migrations():
            text = file.read_text()
            # The one extension this cluster does not have. localdb.sql stands in for it.
            text = re.sub(r"create extension if not exists pg_net[^;]*;", "", text, flags=re.I)
            self.apply(file, text)

    def apply(self, file, text=None):
        text = text if text is not None else file.read_text()
        if COACH in file.parents:
            # Written for the coach site's own tables. Where the app already has the table,
            # an index or policy for a coach column can't apply, so report it and go on.
            done = psql("-f", "-", "-v", "ON_ERROR_STOP=0", sql=text)
            self.skipped += [f"{file.name} {line.split('ERROR:')[1].strip()}" for line in done.stderr.splitlines() if "ERROR:" in line]
            return
        done = psql("-1", "-f", "-", sql=text)
        if done.returncode:
            raise SystemExit(f"{file.name} failed\n{done.stderr}")

    def __exit__(self, *_):
        self.server.send_signal(signal.SIGINT)
        try:
            self.server.wait(10)
        except subprocess.TimeoutExpired:
            self.server.kill()
        shutil.rmtree(self.folder, ignore_errors=True)


def token(account):
    def part(data):
        return base64.urlsafe_b64encode(data).rstrip(b"=").decode()
    now = int(time.time())
    head = part(b'{"alg":"HS256","typ":"JWT"}')
    body = part(json.dumps(dict(sub=account, role="authenticated", aud="authenticated", iat=now, exp=now+3600)).encode())
    mark = hmac.new(SECRET.encode(), f"{head}.{body}".encode(), hashlib.sha256).digest()
    return f"{head}.{body}.{part(mark)}"


class API_Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    lock = threading.Lock()

    def reply(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, text in headers:
            self.send_header(name, text)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        path = urlsplit(self.path)
        if self.headers.get("apikey") != KEY:
            return self.reply(401)
        if path.path.startswith("/rest/v1/"):
            return self.rest(body)
        if path.path == "/auth/v1/token" and parse_qs(path.query).get("grant_type") == ["password"]:
            return self.sign_in(json.loads(body))
        if path.path == "/local/webhooks":
            account = str(uuid.UUID(parse_qs(path.query)["user"][0]))
            rows = value("select coalesce(json_agg(body order by id), '[]') from net.sent where body ->> 'userId' = '%s'" % account)
            return self.reply(200, rows.encode(), [("Content-Type", "application/json")])
        if path.path == "/auth/v1/logout":
            return self.reply(204)
        self.reply(404)

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = do_HEAD = handle_any

    def rest(self, body):
        upstream = HTTPConnection("127.0.0.1", REST, timeout=20)
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "connection", "apikey", "accept-encoding")}
        # Supabase sends the public key as the bearer before sign-in. That is the anonymous role.
        if headers.get("Authorization") == "Bearer "+KEY:
            del headers["Authorization"]
        upstream.request(self.command, self.path.removeprefix("/rest/v1"), body or None, headers)
        answer = upstream.getresponse()
        data = answer.read()
        keep = [(k, v) for k, v in answer.getheaders() if k.lower() in ("content-type", "content-range", "location", "preference-applied")]
        self.reply(answer.status, data, keep)

    def sign_in(self, form):
        """Create the account on first use, so the sign-up trigger runs as it does in production."""
        email = str(form.get("email", ""))
        if not re.fullmatch(r"[a-z0-9.-]{1,60}@atlas\.invalid", email) or len(str(form.get("password", ""))) < 6:
            return self.reply(400, b'{"error_code":"invalid_credentials","msg":"Invalid login credentials"}')
        with API_Handler.lock:
            account = value(f"select id from auth.users where email = '{email}'") or value(
                f"insert into auth.users (email) values ('{email}') returning id")
        now = "2026-01-01T12:00:00Z"
        user = dict(id=account, aud="authenticated", role="authenticated", email=email, app_metadata={},
                    user_metadata={}, created_at=now, updated_at=now, is_anonymous=False)
        self.reply(200, json.dumps(dict(access_token=token(account), token_type="bearer", expires_in=3600,
                                        expires_at=int(time.time())+3600, refresh_token=uuid.uuid4().hex, user=user)).encode(),
                   [("Content-Type", "application/json")])

    def log_message(self, *_):
        pass


class Service:
    def __init__(self, database, api=True):
        self.database, self.api = database, api

    def __enter__(self):
        if self.api and not free(API):
            raise SystemExit(f"Port {API} is in use. Run this through tools/astra/pair verify")
        config = self.database.folder/"postgrest.conf"
        config.write_text(f'''db-uri = "postgres://authenticator@127.0.0.1:{DB}/postgres"
db-schemas = "public"
db-anon-role = "anon"
db-max-rows = 1000
jwt-secret = "{SECRET}"
server-host = "127.0.0.1"
server-port = {REST}
log-level = "crit"
''')
        # The alert trigger does nothing until both of these are set.
        value("insert into vault.decrypted_secrets (name, decrypted_secret) values "
              "('friend_activity_webhook_url', 'http://atlas.invalid/alert'), ('friend_activity_webhook_secret', 'local')")
        self.rest = subprocess.Popen([POSTGREST, config], stdout=subprocess.DEVNULL, stderr=self.database.log.open("a"))
        until(lambda: not free(REST), "PostgREST")
        if not self.api:
            return self
        self.http = ThreadingHTTPServer(("127.0.0.1", API), API_Handler)
        threading.Thread(target=self.http.serve_forever, daemon=True).start()
        return self

    def __exit__(self, *_):
        if self.api:
            self.http.shutdown()
        self.rest.terminate()
        self.rest.wait(10)


def check():
    count = 0
    for file in sorted((ROOT/"supabase/tests").glob("*.sql")):
        done = psql("-f", str(file))
        if done.returncode:
            raise SystemExit(f"{file.name} failed\n{done.stdout}{done.stderr}")
        count += 1
    print(f"Applied {len(list(migrations()))} migrations. SQL tests passed {count}/{count}.")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    if sys.argv[1:] == ["check"]:
        with Database() as database:
            for line in database.skipped:
                print("Not applied", line)
            check()
    elif sys.argv[1:2] == ["run"] and len(sys.argv) > 2:
        with Database() as database, Service(database):
            environment = dict(os.environ, TEST_RUNNER_ATLAS_LOCAL_DB="1", ATLAS_LOCAL_DB="1")
            code = subprocess.run(sys.argv[2:], env=environment).returncode
        sys.exit(code)
    else:
        raise SystemExit(__doc__)
