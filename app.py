import os
import psycopg2
from dotenv import load_dotenv
from flask import Flask, jsonify, request

# Load variables from a local .env file when developing locally.
# Environment variables already set in Docker, CI/CD, or on a VM take priority.
load_dotenv()

app = Flask(__name__)

# Read database connection details and port from the environment rather than hardcoding them.
DATABASE_URL = os.getenv("DATABASE_URL")
MAX_NOTE_LENGTH = 255


def get_db_connection():
    """Open and return a new connection to PostgreSQL."""
    if not DATABASE_URL:
        raise RuntimeError("DATABASE_URL environment variable is not set")
    return psycopg2.connect(DATABASE_URL)


def validate_note(payload: dict) -> tuple[bool, str]:
    """Validate incoming request data before interacting with the database."""
    if "note" not in payload or payload["note"] is None:
        return False, "Field 'note' is required"

    if not isinstance(payload["note"], str):
        return False, "Field 'note' must be a string"

    cleaned_note = payload["note"].strip()
    if not cleaned_note:
        return False, "Field 'note' cannot be empty"

    # Keep length within VARCHAR(255) defined in schema.sql.
    if len(cleaned_note) > MAX_NOTE_LENGTH:
        return False, f"Field 'note' must be {MAX_NOTE_LENGTH} characters or fewer"

    return True, cleaned_note


@app.route("/", methods=["GET"])
def index():
    """Return service status and the 5 most recent visits from PostgreSQL."""
    conn = get_db_connection()
    try:
        with conn.cursor() as cur:
            # Parameterized LIMIT (%s) keeps values separate from SQL syntax.
            cur.execute(
                "SELECT id, visitor_note, created_at FROM visits ORDER BY id DESC LIMIT %s;",
                (5,),
            )
            rows = cur.fetchall()
    finally:
        # Always close the connection so connections are not leaked on errors.
        conn.close()

    visits = [
        {
            "id": row[0],
            "note": row[1],
            "created_at": row[2].isoformat(),
        }
        for row in rows
    ]
    return jsonify({"status": "ok", "recent_visits": visits}), 200


@app.route("/visit", methods=["POST"])
def add_visit():
    """Validate input and insert a new visit record using a parameterized statement."""
    payload = request.get_json(silent=True)
    if not isinstance(payload, dict):
        return jsonify({"error": "Request body must be valid JSON"}), 400

    is_valid, result = validate_note(payload)
    if not is_valid:
        return jsonify({"error": result}), 400

    note = result
    conn = get_db_connection()
    try:
        with conn.cursor() as cur:
            # Parameterized INSERT (%s) with a single-element tuple (note,) ensures
            # user input is treated strictly as data, preventing SQL injection.
            cur.execute(
                "INSERT INTO visits (visitor_note) VALUES (%s) RETURNING id, created_at;",
                (note,),
            )
            new_id, created_at = cur.fetchone()
        # Commit explicitly so the new row is persisted in PostgreSQL.
        conn.commit()
    finally:
        conn.close()

    return (
        jsonify(
            {
                "id": new_id,
                "note": note,
                "created_at": created_at.isoformat(),
            }
        ),
        201,
    )


@app.route("/health", methods=["GET"])
def health():
    """Check that the Flask app is running and can connect to PostgreSQL."""
    try:
        conn = get_db_connection()
        conn.close()
        return jsonify({"status": "healthy", "database": "connected"}), 200
    except Exception as exc:
        return jsonify({"status": "unhealthy", "error": str(exc)}), 500


if __name__ == "__main__":
    host = os.getenv("HOST", "127.0.0.1")
    port = int(os.getenv("PORT", "8000"))
    debug = os.getenv("FLASK_DEBUG", "false").lower() == "true"
    app.run(host=host, port=port, debug=debug)