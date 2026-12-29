-- The verdict's comparison (scripts/compare.sh), driven the way the workflow drives it: run
-- records written to directories, the script run over them, its exit and its words read back.

local HEAD = "1111111111111111111111111111111111111111"
local OTHER = "2222222222222222222222222222222222222222"
local BASE = "3333333333333333333333333333333333333333"

local SCRIPT = fs.exists("scripts/compare.sh") and "scripts/compare.sh" or "../scripts/compare.sh"

-- A scratch directory per test, with `head/`, `base/` and the retired list beside them.
local scratch = prova.fixture("scratch", Scope.Test, function(ctx)
  return ctx:tempdir("records")
end)

local function json_string(s)
  return '"' .. s:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

-- Writes one run record: `executed` maps a proof to its status, as prova writes it.
local function record(dir, name, commit, executed)
  local parts = {}
  for proof, status in pairs(executed) do
    parts[#parts + 1] = json_string(proof) .. ": " .. json_string(status)
  end
  local verdict = "green"
  for _, status in pairs(executed) do
    if status == "failed" then verdict = "red" elseif status == "flaky" and verdict ~= "red" then verdict = "flaky" end
  end
  local body = '{ "schema": 5, "commit": ' .. json_string(commit)
    .. ', "verdict": ' .. json_string(verdict)
    .. ', "executed": { ' .. table.concat(parts, ", ") .. " } }"
  fs.write(dir .. "/" .. name .. "/last-run.json", body)
end

local function compare(dir, extra)
  local cmd = { "bash", SCRIPT, "--head-sha", HEAD, "--head", dir .. "/head", "--base", dir .. "/base" }
  for _, a in ipairs(extra or {}) do cmd[#cmd + 1] = a end
  return shell.run(cmd, { merge_stderr = true, timeout = "30s" })
end

local BOTH = { ["a.prova › one"] = "passed", ["a.prova › two"] = "passed" }

prova.test("a head that passes every base proof passes", {
  covers = "docs/design.md#base-proofs-still-pass",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, {
    ["a.prova › one"] = "passed", ["a.prova › two"] = "passed", ["a.prova › three"] = "passed",
  })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):contains("2 base proofs still pass")
end)

prova.test("a base proof missing from the head fails, by name", {
  covers = "docs/design.md#base-proofs-still-pass",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("a.prova › two")
  t:expect(r.stdout):never():contains("a.prova › one\n")
end)

prova.test("a base proof that only skipped on the head fails", {
  covers = "docs/design.md#base-proofs-still-pass",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed", ["a.prova › two"] = "skipped" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("a.prova › two")
end)

prova.test("a proof passing in any head record counts, across jobs", {
  covers = "docs/design.md#base-proofs-still-pass",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-unit", BASE, { ["a.prova › one"] = "passed" })
  record(dir, "base/prova-results-docker", BASE, { ["b.prova › boots"] = "passed" })
  record(dir, "head/prova-results-unit", HEAD, { ["a.prova › one"] = "passed" })
  record(dir, "head/prova-results-docker", HEAD, { ["b.prova › boots"] = "passed" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(0)
end)

prova.test("a failed proof on the head fails, by name", {
  covers = "docs/design.md#red-head-fails",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed", ["a.prova › two"] = "failed" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("failed: a.prova › two")
end)

prova.test("a flaky proof on the head fails, even one the base never had", {
  covers = "docs/design.md#red-head-fails",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, {
    ["a.prova › one"] = "passed", ["a.prova › two"] = "passed", ["a.prova › new"] = "flaky",
  })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("flaky: a.prova › new")
end)

prova.test("a retired proof may leave the suite", {
  covers = "docs/design.md#retirement-is-listed",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed" })
  fs.write(dir .. "/retired.txt", "# YP6M-0000: two is folded into one\na.prova › two\n")
  local r = compare(dir, { "--retired", dir .. "/retired.txt" })
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):contains("retired: a.prova › two")
end)

prova.test("a retired list naming a different proof doesn't excuse a missing one", {
  covers = "docs/design.md#retirement-is-listed",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed" })
  fs.write(dir .. "/retired.txt", "a.prova › twenty\n")
  local r = compare(dir, { "--retired", dir .. "/retired.txt" })
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("a.prova › two")
end)

prova.test("no head record fails and says how to produce one", {
  covers = "docs/design.md#head-records-required",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  fs.write(dir .. "/head/.keep", "")
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("no run record for " .. HEAD)
  t:expect(r.stdout):contains("prova-rs/run-action")
end)

prova.test("a head record made for another commit is refused", {
  covers = "docs/design.md#records-for-head-only",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", OTHER, BOTH)
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains(OTHER)
end)

prova.test("one stale record among good ones is still refused", {
  covers = "docs/design.md#records-for-head-only",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/prova-results-suite", HEAD, BOTH)
  record(dir, "head/prova-results-old", OTHER, { ["a.prova › gone"] = "passed" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains(OTHER)
end)

local function workflow(dir, name, path)
  fs.write(dir .. "/" .. name .. "/.workflow", path .. "\n")
end

prova.test("no base record passes a green head, saying there was no baseline", {
  covers = "docs/design.md#no-baseline-requires-green",
}, function(t)
  local dir = t:use(scratch)
  fs.write(dir .. "/base/.keep", "")
  record(dir, "head/prova-results-suite", HEAD, BOTH)
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):contains("no baseline")
end)

prova.test("no base record still fails a red head, by name", {
  covers = "docs/design.md#no-baseline-requires-green",
}, function(t)
  local dir = t:use(scratch)
  fs.write(dir .. "/base/.keep", "")
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "passed", ["a.prova › two"] = "failed" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("failed: a.prova › two")
end)

prova.test("no base record fails a head where nothing passed", {
  covers = "docs/design.md#no-baseline-requires-green",
}, function(t)
  local dir = t:use(scratch)
  fs.write(dir .. "/base/.keep", "")
  record(dir, "head/prova-results-suite", HEAD, { ["a.prova › one"] = "skipped" })
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("no proof passed on the head")
end)

prova.test("a base where nothing passed is no baseline, and a green head passes", {
  covers = "docs/design.md#no-baseline-requires-green",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, { ["a.prova › one"] = "skipped" })
  record(dir, "head/prova-results-suite", HEAD, BOTH)
  local r = compare(dir)
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):contains("no baseline")
end)

prova.test("a record from a workflow the pull request changes is warned, by file", {
  covers = "docs/design.md#changed-workflow-warned",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/1-prova-results-suite", HEAD, BOTH)
  workflow(dir, "head/1-prova-results-suite", ".github/workflows/ci.yaml")
  fs.write(dir .. "/changed.txt", "README.md\n.github/workflows/ci.yaml\n")
  local r = compare(dir, { "--changed", dir .. "/changed.txt" })
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):contains("WARN")
  t:expect(r.stdout):contains(".github/workflows/ci.yaml")
end)

prova.test("a record from an unchanged workflow is not warned", {
  covers = "docs/design.md#changed-workflow-warned",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/1-prova-results-suite", HEAD, BOTH)
  workflow(dir, "head/1-prova-results-suite", ".github/workflows/ci.yaml")
  fs.write(dir .. "/changed.txt", "README.md\n.github/workflows/other.yaml\n")
  local r = compare(dir, { "--changed", dir .. "/changed.txt" })
  t:expect(r.code, r.stdout):equals(0)
  t:expect(r.stdout):never():contains("WARN")
end)

prova.test("the warning never makes a red head green", {
  covers = "docs/design.md#changed-workflow-warned",
}, function(t)
  local dir = t:use(scratch)
  record(dir, "base/prova-results-suite", BASE, BOTH)
  record(dir, "head/1-prova-results-suite", HEAD, { ["a.prova › one"] = "passed" })
  workflow(dir, "head/1-prova-results-suite", ".github/workflows/ci.yaml")
  fs.write(dir .. "/changed.txt", ".github/workflows/ci.yaml\n")
  local r = compare(dir, { "--changed", dir .. "/changed.txt" })
  t:expect(r.code, r.stdout):equals(1)
  t:expect(r.stdout):contains("WARN")
  t:expect(r.stdout):contains("a.prova › two")
end)
