local marks = require("glabui.marks")

describe("glabui.marks", function()
  it("drops a mark when the line counts change", function()
    local project = "group/repo-" .. tostring(vim.uv.hrtime())
    local iid = 42
    local counts = { ["a.lua"] = { added = 2, deleted = 1 } }
    local saved = marks.toggle(project, iid, "a.lua", counts, {})
    assert.equals(2, saved["a.lua"].added)
    local again = marks.load(project, iid, counts)
    assert.equals(1, again["a.lua"].deleted)
    local changed = marks.load(project, iid, { ["a.lua"] = { added = 3, deleted = 1 } })
    assert.is_nil(changed["a.lua"])
    vim.fn.delete(marks.path(project, iid))
  end)
end)
