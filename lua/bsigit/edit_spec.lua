local edit = require("bsigit.edit")

describe("bsigit.edit", function()
  it("builds a field form and a payload from the selected values", function()
    local form = edit.from_item("mr", {
      iid = 42,
      title = "Draft: Fix thing",
      draft = true,
      target_branch = "main",
      description = "See the log",
      labels = { "bug" },
      assignees = { "ann" },
      assignee_ids = { 3 },
      reviewers = { "bea" },
      reviewer_ids = { 4 },
      milestone = "v1",
      milestone_id = 9,
    })
    assert.equals("Fix thing", form.title)
    assert.equals("Draft", form.status)
    local text = edit.render(form)
    assert.is_truthy(text:find("> Title", 1, true))
    assert.is_truthy(text:find("Fix thing", 1, true))
    assert.is_truthy(text:find("Target Branch", 1, true))
    assert.is_truthy(text:find("Labels", 1, true))
    local body = edit.payload(form)
    assert.equals("Draft: Fix thing", body.title)
    assert.equals("See the log", body.description)
    assert.equals("main", body.target_branch)
    assert.equals("bug", body.labels)
    assert.same({ 3 }, body.assignee_ids)
    assert.same({ 4 }, body.reviewer_ids)
    assert.equals(9, body.milestone_id)
    form.title = ""
    assert.is_nil(edit.payload(form))
    local ok = edit.set_title(form, "  ")
    assert.is_false(ok)
    local field = { key = "labels", label = "Labels" }
    local choices = edit.choices(field, { { name = "ui" } }, form)
    local pick = edit.pick_state(form, field, choices)
    edit.move_pick(pick, 1)
    edit.toggle_pick(pick)
    edit.apply_pick(form, pick)
    assert.same({ "bug", "ui" }, form.labels)
  end)
end)