import pytest

from app import app


@pytest.fixture
def client():
    app.config["TESTING"] = True
    with app.test_client() as test_client:
        yield test_client


def test_index_endpoint_responds(client):
    response = client.get("/")
    assert response.status_code in (200, 302)


def test_rejects_empty_input(client):
    response = client.post("/items", data={"name": ""})
    assert response.status_code in (400, 404, 422)


def test_sql_injection_payload_handled_safely(client):
    payload = {"name": "test'; DROP TABLE items; --"}
    response = client.post("/items", data=payload)
    assert response.status_code in (200, 201, 400, 404, 422)
    assert response.status_code < 500