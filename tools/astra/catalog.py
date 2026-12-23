"""Synthetic simulator contracts. No real accounts, mail or outbound network."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import base64
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import threading
import time
import uuid
from urllib.parse import parse_qs, urlsplit

seed = Path("supabase/migrations/20260329020000_default_exercises.sql").read_text()
rows = [dict(id=str(uuid.uuid5(uuid.NAMESPACE_URL, "atlas-test/" + name)),
             name=name, muscle_group=muscle, category=kind, is_default=True, created_by=None)
        for name, muscle, kind in re.findall(
            r"\('([^']+)',\s*'([^']+)',\s*'([^']+)',\s*true,\s*null\)", seed, re.I)]
if not any(row["name"] == "Bench Press" for row in rows):
    raise SystemExit("Missing exercise seed")


class Catalog(BaseHTTPRequestHandler):
    # One outstanding recovery for the serial UI suite. Synthetic identities
    # live in this process only. Nothing in this server forwards a request.
    challenge = None
    session = None
    retry = False
    lock = threading.Lock()

    def exchange(self, payload):
        verifier = payload.get("code_verifier")
        if payload.get("auth_code") != "atlas-local-reset" or not isinstance(verifier, str):
            self.send_error(403)
            return
        digest = hashlib.sha256(verifier.encode()).digest()
        challenge = base64.urlsafe_b64encode(digest).decode().rstrip("=")
        with Catalog.lock:
            if challenge != Catalog.challenge:
                self.send_error(403)
                return
            Catalog.challenge = None
        self.start_session("restore@atlas.invalid")

    def start_session(self, address):
        now = "2026-01-01T12:00:00Z"
        user = dict(id=str(uuid.uuid4()), aud="authenticated", role="authenticated",
                    email=address, app_metadata={}, user_metadata={},
                    created_at=now, updated_at=now, is_anonymous=False)
        with Catalog.lock:
            identity = uuid.uuid4().hex
            Catalog.session = (identity, user)
            Catalog.retry = False
        self.respond(200, dict(access_token=identity, token_type="bearer",
                               expires_in=3600, expires_at=int(time.time())+3600,
                               refresh_token=uuid.uuid4().hex, user=user))

    def do_PUT(self):
        size = int(self.headers.get("Content-Length", 0))
        if (urlsplit(self.path).path != "/auth/v1/user" or not 0 < size < 4096
                or self.headers.get("apikey") != "local-simulator-only"):
            self.send_error(403)
            return
        try:
            payload = json.loads(self.rfile.read(size))
        except (ValueError, TypeError):
            self.send_error(400)
            return
        if (not isinstance(payload, dict) or not isinstance(payload.get("password"), str)
                or len(payload["password"]) < 6):
            self.send_error(400)
            return
        with Catalog.lock:
            if not Catalog.session or self.headers.get("Authorization") != "Bearer " + Catalog.session[0]:
                self.send_error(401)
                return
            user = Catalog.session[1]
            retry = Catalog.retry
            Catalog.retry = True
        # Exercise a transient rejection and successful retry. Never store the draft.
        time.sleep(1.5)
        if not retry:
            self.respond(400, {"error_code": "unexpected_failure", "msg": "Request failed"})
        else:
            self.respond(200, user)

    def do_GET(self):
        path = urlsplit(self.path).path
        if path not in ["/rest/v1/exercises", "/rest/v1/workout_sets"]:
            self.send_error(404)
            return
        self.respond(200, rows if path.endswith("exercises") else [])

    def do_POST(self):
        # Limit fixtures to this device-only URL and synthetic test address.
        target = urlsplit(self.path)
        size = int(self.headers.get("Content-Length", 0))
        if not 0 < size < 4096 or self.headers.get("apikey") != "local-simulator-only":
            self.send_error(403)
            return
        try:
            payload = json.loads(self.rfile.read(size))
        except (ValueError, TypeError):
            self.send_error(400)
            return
        if not isinstance(payload, dict):
            self.send_error(400)
            return
        query = parse_qs(target.query)
        if (target.path == "/auth/v1/token" and query.get("grant_type") == ["password"]
                and payload.get("email") == "entry@atlas.invalid"
                and isinstance(payload.get("password"), str) and len(payload["password"]) >= 6):
            self.start_session(payload["email"])
            return
        if target.path == "/auth/v1/token" and query.get("grant_type") == ["pkce"]:
            self.exchange(payload)
            return
        if (target.path == "/auth/v1/recover" and payload.get("email") == "restore@atlas.invalid"
                and query.get("redirect_to") == ["atlas://auth-callback"]
                and payload.get("code_challenge_method") == "s256" and payload.get("code_challenge")):
            with Catalog.lock:
                Catalog.challenge = payload["code_challenge"]
            self.respond(200, {})
            return
        if (payload.get("email") == "offline@atlas.invalid"
                and target.path == "/auth/v1/token"):
            # Drop this transport before sending headers. No HTTP error body.
            self.close_connection = True
            return
        if payload.get("email") != "set@atlas.invalid":
            self.send_error(403)
            return
        if target.path == "/auth/v1/recover" and query.get("redirect_to") == ["atlas://auth-callback"]:
            self.respond(200, {})
        elif target.path == "/auth/v1/token" and query.get("grant_type") == ["password"]:
            time.sleep(2)
            self.respond(400, {"error_code": "invalid_credentials", "msg": "Sign-in failed"})
        elif target.path == "/auth/v1/signup":
            now = "2026-01-01T12:00:00Z"
            self.respond(200, dict(id=str(uuid.uuid4()), aud="authenticated", role="authenticated",
                                   email=payload["email"], app_metadata={}, user_metadata={},
                                   created_at=now, updated_at=now, confirmation_sent_at=now,
                                   is_anonymous=False))
        else:
            self.send_error(404)

    def respond(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 54321), Catalog) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            result = subprocess.run(sys.argv[1:])
        finally:
            server.shutdown()
            thread.join()
    sys.exit(result.returncode)
