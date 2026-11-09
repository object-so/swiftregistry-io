import { describe, it } from "vitest";
import assert from "node:assert/strict";
import { parseHostMigration, isLegacyHost, legacyRecoveryPageAllowed } from "./host-migration";
import * as migration from "./host-migration";

const primary = "https://console.fixture.invalid";
const legacy = "https://app.fixture.invalid";
const deadline = "2030-01-01T00:00:00Z";
const until = Date.parse(deadline);

describe("bounded legacy login surface", () => {
  it("requires a complete explicit configuration", () => {
    for (const values of [[primary, undefined, undefined], [primary, legacy, undefined], [undefined, legacy, deadline], [primary, undefined, deadline], [primary, "", ""]]) {
      assert.equal(parseHostMigration(...values as [string | undefined, string | undefined, string | undefined]), null);
    }
  });

  it("rejects credentials, paths, queries, fragments and an unchanged RP host", () => {
    for (const value of ["https://user:secret@app.fixture.invalid", "https://@app.fixture.invalid", legacy + "/path", legacy + "?", legacy + "?x=1", legacy + "#", legacy + "#token=x", "http://app.fixture.invalid", primary, primary + ":444", " https://app.fixture.invalid", "https://app.fixture.invalid\n"]) {
      assert.equal(parseHostMigration(primary, value, deadline), null, value);
    }
  });

  it("uses a canonical UTC deadline and rejects invalid calendar dates", () => {
    for (const value of ["not-a-date", "2030-02-31T00:00:00Z", "2030-01-01", "2030-01-01T00:00:00.000Z", "2030-01-01T09:00:00+09:00"]) {
      assert.equal(parseHostMigration(primary, legacy, value), null, value);
    }
    assert.equal(parseHostMigration(primary, legacy, deadline)?.until, until);
  });

  it("matches only the configured legacy authority", () => {
    const config = parseHostMigration(primary, legacy, deadline);
    assert.ok(config);
    for (const host of ["app.fixture.invalid", "APP.fixture.invalid:443"]) assert.equal(isLegacyHost(config, host), true);
    for (const host of [null, "attacker.invalid", "app.fixture.invalid.attacker.invalid", "app.fixture.invalid:444", "app.fixture.invalid/path", "user@app.fixture.invalid"]) assert.equal(isLegacyHost(config, host), false);
  });

  it("allows only GET/HEAD recovery pages during the window", () => {
    const config = parseHostMigration(primary, legacy, deadline);
    for (const locale of ["ko", "en", "ja"]) {
      for (const method of ["GET", "HEAD"]) assert.equal(legacyRecoveryPageAllowed(config, "app.fixture.invalid", `/${locale}/login`, method, until - 1), true);
      assert.equal(legacyRecoveryPageAllowed(config, "app.fixture.invalid", `/${locale}/login/`, "GET", until - 1), true);
      for (const path of [`/${locale}/dashboard`, `/${locale}/account`, `/${locale}/invite`, `/${locale}/reset-password`, `/${locale}/login/child`, `/${locale}/%6cogin`]) assert.equal(legacyRecoveryPageAllowed(config, "app.fixture.invalid", path, "GET", until - 1), false);
    }
    assert.equal(legacyRecoveryPageAllowed(config, "app.fixture.invalid", "/ko/login", "POST", until - 1), false);
    assert.equal(legacyRecoveryPageAllowed(config, "app.fixture.invalid", "/ko/login", "GET", until), false);
    assert.equal(legacyRecoveryPageAllowed(config, "console.fixture.invalid", "/ko/login", "GET", until - 1), false);
  });

  it("permits HTTP only for explicitly nonproduction loopback configuration", () => {
    assert.equal(parseHostMigration("http://localhost:3000", "http://127.0.0.1:3000", deadline), null);
    assert.ok(parseHostMigration("http://localhost:3000", "http://127.0.0.1:3000", deadline, false));
    assert.equal(parseHostMigration("http://console.fixture.invalid", "http://app.fixture.invalid", deadline, false), null);
  });

  it("keeps only validated invitation fragments when a legacy login requires a fresh primary login", () => {
    assert.equal(typeof migration.legacyLoginURL, "function");
    const config = parseHostMigration(primary, legacy, deadline);
    assert.equal(migration.legacyLoginURL(config, "app.fixture.invalid", "ko", "/ko/dashboard"), primary + "/ko/login");
    assert.equal(migration.legacyLoginURL(config, "app.fixture.invalid", "ko", "/ko/invite#token=invite_dummy_token"), primary + "/ko/login?next=%2Fko%2Finvite#token=invite_dummy_token");
    for (const path of ["https://attacker.invalid", "//attacker.invalid", "/en/invite#token=dummy", "/ko/invite#token=dummy&session=secret", "/ko/dashboard#token=secret"]) {
      assert.equal(migration.legacyLoginURL(config, "app.fixture.invalid", "ko", path), primary + "/ko/login");
    }
    assert.equal(migration.legacyLoginURL(config, "console.fixture.invalid", "ko", "/ko/dashboard"), null);
    assert.equal(migration.legacyLoginURL(config, "app.fixture.invalid", "../en", "/ko/dashboard"), null);
  });
});
