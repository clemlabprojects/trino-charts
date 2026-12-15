"""Creates the default catalog through the Polaris management API, or updates its S3 credentials.

Settings come from the environment (see the chart's catalog Job); secrets are read from files and never
printed. Idempotent: an existing catalog keeps its locations and only gets the current S3 credentials.
"""
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ["POLARIS_URL"].rstrip("/")
REALM = os.environ["POLARIS_REALM"]
REALM_HEADER = os.environ.get("POLARIS_REALM_HEADER", "Polaris-Realm")
NAME = os.environ["CATALOG_NAME"]


def read(path):
    with open(path) as handle:
        return handle.read().strip()


CA_FILE = os.environ.get("POLARIS_CA_FILE", "")
CONTEXT = ssl.create_default_context(cafile=CA_FILE) if CA_FILE and os.path.exists(CA_FILE) else None


def call(method, path, body=None, token=None, form=None):
    headers = {REALM_HEADER: REALM, "Accept": "application/json"}
    data = None
    if form is not None:
        data = urllib.parse.urlencode(form).encode()
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    elif body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    request = urllib.request.Request(BASE + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=30, context=CONTEXT) as response:
            text = response.read().decode()
            return response.status, (json.loads(text) if text else {})
    except urllib.error.HTTPError as err:
        text = err.read().decode(errors="replace")
        try:
            return err.code, json.loads(text)
        except ValueError:
            return err.code, {"message": text[:500]}


def token():
    form = {
        "grant_type": "client_credentials",
        "client_id": read("/etc/polaris/root/client-id"),
        "client_secret": read("/etc/polaris/root/client-secret"),
        "scope": "PRINCIPAL_ROLE:ALL",
    }
    deadline = time.time() + int(os.environ.get("WAIT_SECONDS", "600"))
    while True:
        try:
            status, body = call("POST", "/api/catalog/v1/oauth/tokens", form=form)
            if status == 200 and body.get("access_token"):
                return body["access_token"]
            reason = "HTTP %s %s" % (status, body.get("error_description") or body.get("message") or "")
        except OSError as err:
            reason = str(err)
        if time.time() > deadline:
            sys.exit("Polaris did not issue a token for the root principal: %s" % reason)
        print("waiting for Polaris (%s)" % reason, flush=True)
        time.sleep(5)


def main():
    access_token = token()
    base_location = os.environ["CATALOG_BASE_LOCATION"]
    allowed = [x for x in os.environ.get("CATALOG_ALLOWED_LOCATIONS", "").split(",") if x] or [base_location]
    s3_properties = {
        "s3.access-key-id": read("/etc/polaris/catalog-s3/access-key"),
        "s3.secret-access-key": read("/etc/polaris/catalog-s3/secret-key"),
    }
    # Engines drop a table with its files (Trino always asks for a purge), which Polaris refuses unless the catalog
    # allows it. Kept on an existing catalog too, so an upgrade fixes a catalog this job made before.
    managed = dict(s3_properties)
    managed["polaris.config.drop-with-purge.enabled"] = os.environ.get("CATALOG_DROP_WITH_PURGE", "true")
    storage = {
        "storageType": "S3",
        "allowedLocations": allowed,
        "region": os.environ.get("S3_REGION") or "us-east-1",
        "pathStyleAccess": os.environ.get("S3_PATH_STYLE_ACCESS", "true") == "true",
        "stsUnavailable": True,
    }
    if os.environ.get("S3_ENDPOINT"):
        storage["endpoint"] = os.environ["S3_ENDPOINT"]

    path = "/api/management/v1/catalogs/" + urllib.parse.quote(NAME, safe="")
    status, current = call("GET", path, token=access_token)
    if status == 404:
        properties = {"default-base-location": base_location}
        properties.update(managed)
        body = {"catalog": {"name": NAME, "type": "INTERNAL", "properties": properties,
                            "storageConfigInfo": storage}}
        status, answer = call("POST", "/api/management/v1/catalogs", body, token=access_token)
        if status not in (200, 201):
            sys.exit("creating catalog %s failed: HTTP %s %s" % (NAME, status, answer.get("error", answer)))
        print("catalog %s created at %s" % (NAME, base_location))
    elif status == 200:
        properties = dict(current.get("properties") or {})
        if all(properties.get(k) == v for k, v in managed.items()):
            print("catalog %s exists, S3 credentials and drop-with-purge unchanged" % NAME)
        else:
            properties.update(managed)
            body = {"currentEntityVersion": current["entityVersion"], "properties": properties}
            status, answer = call("PUT", path, body, token=access_token)
            if status != 200:
                sys.exit("updating catalog %s failed: HTTP %s %s" % (NAME, status, answer.get("error", answer)))
            print("catalog %s exists, S3 credentials and drop-with-purge updated" % NAME)
    else:
        sys.exit("reading catalog %s failed: HTTP %s %s" % (NAME, status, current.get("error", current)))

    # Internal authorization: a catalog role that manages the catalog's content, given to principal roles.
    roles = [r for r in os.environ.get("GRANT_TO_PRINCIPAL_ROLES", "").split(",") if r]
    if roles:
        role = NAME + "_admin"
        call("POST", path + "/catalog-roles", {"catalogRole": {"name": role}}, token=access_token)
        call("PUT", path + "/catalog-roles/%s/grants" % role,
             {"grant": {"type": "catalog", "privilege": "CATALOG_MANAGE_CONTENT"}}, token=access_token)
        for principal_role in roles:
            call("POST", "/api/management/v1/principal-roles", {"principalRole": {"name": principal_role}},
                 token=access_token)
            status, answer = call("PUT", "/api/management/v1/principal-roles/%s/catalog-roles/%s"
                                  % (urllib.parse.quote(principal_role, safe=""), urllib.parse.quote(NAME, safe="")),
                                  {"catalogRole": {"name": role}}, token=access_token)
            print("principal role %s -> catalog role %s: HTTP %s" % (principal_role, role, status))


if __name__ == "__main__":
    main()
