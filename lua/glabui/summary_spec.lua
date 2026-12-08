local summary = require("glabui.summary")
local config = require("bsi.config")

describe("glabui.summary", function()
  local previous
  local previous_chars

  before_each(function()
    previous = config.glabui_summary_cmd
    previous_chars = config.glabui_summary_chars
  end)

  after_each(function()
    config.glabui_summary_cmd = previous
    config.glabui_summary_chars = previous_chars
  end)

  local function wait_for(body)
    local got
    body(function(text, err, log)
      got = { text = text, err = err, log = log }
    end)
    assert.is_true(vim.wait(4000, function()
      return got ~= nil
    end))
    return got
  end

  it("passes the diff to the summary command on stdin", function()
    config.glabui_summary_cmd = { "cat" }
    local got = wait_for(function(cb)
      summary.run("alpha\nbeta\n", cb)
    end)
    assert.equals("alpha\nbeta", got.text)
  end)

  it("runs a string command with the diff on stdin", function()
    config.glabui_summary_cmd = "cat"
    local got = wait_for(function(cb)
      summary.run("gamma\n", cb)
    end)
    assert.equals("gamma", got.text)
  end)

  it("reports a failed summary command", function()
    config.glabui_summary_cmd = { "false" }
    local got = wait_for(function(cb)
      summary.run("diff\n", cb)
    end)
    assert.is_nil(got.text)
    assert.equals("Summary command failed", got.err)
  end)

  it("reports the summary error under progress noise", function()
    config.glabui_summary_cmd = "echo Working... >&2; echo 'model missing' >&2; exit 1"
    local got = wait_for(function(cb)
      summary.run("diff\n", cb)
    end)
    assert.is_nil(got.text)
    assert.equals("model missing", got.err)
    assert.same({ "model missing" }, got.log)
  end)

  it("sends a short diff unchanged", function()
    config.glabui_summary_cmd = { "cat" }
    local diff = "diff --git a/src/a.go b/src/a.go\n+kept\n"
    local got = wait_for(function(cb)
      summary.run(diff, cb)
    end)
    assert.equals("diff --git a/src/a.go b/src/a.go\n+kept", got.text)
    assert.is_falsy(got.text:find("omitted", 1, true))
  end)

  it("shortens a diff that exceeds the model limit", function()
    config.glabui_summary_cmd = { "cat" }
    config.glabui_summary_chars = 1800
    local small = "diff --git a/src/a.go b/src/a.go\n+kept\n"
    local huge = "diff --git a/src/huge.go b/src/huge.go\n+" .. string.rep("H", 8000) .. "HUGEEND\n"
    local lock = "diff --git a/package-lock.json b/package-lock.json\n+" .. string.rep("L", 8000) .. "LOCKEND\n"
    local got = wait_for(function(cb)
      summary.run(huge .. lock .. small, cb)
    end)
    assert.is_true(#got.text <= 1800)
    assert.is_truthy(got.text:find("+kept", 1, true))
    assert.is_truthy(got.text:find("src/huge.go omitted", 1, true))
    assert.is_truthy(got.text:find("package-lock.json omitted", 1, true))
    assert.is_falsy(got.text:find("HUGEEND", 1, true))
    assert.is_falsy(got.text:find("LOCKEND", 1, true))
  end)

  it("truncates a single patch that is larger than the limit", function()
    config.glabui_summary_cmd = { "cat" }
    config.glabui_summary_chars = 500
    local huge = "diff --git a/src/only.go b/src/only.go\n+" .. string.rep("H", 4000) .. "ONLYEND\n"
    local got = wait_for(function(cb)
      summary.run(huge, cb)
    end)
    assert.is_true(#got.text <= 500)
    assert.is_truthy(got.text:find("truncated", 1, true))
    assert.is_truthy(got.text:find("src/only.go", 1, true))
    assert.is_falsy(got.text:find("ONLYEND", 1, true))
  end)
end)
