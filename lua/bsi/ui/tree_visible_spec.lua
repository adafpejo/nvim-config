local tree_mod = require("bsi.ui.tree")
local numstat = require("bsi.git.numstat")

local function touch(path)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local fd = assert(vim.uv.fs_open(path, "w", 420))
  vim.uv.fs_close(fd)
end

local function silent_numstat()
  return {
    fetch_async = function(_, cb)
      cb(nil)
    end,
    format = numstat.format,
  }
end

local function visible_names(t)
  local names = {}
  for _, node in ipairs(t:get_visible_nodes()) do
    names[node.name] = node
  end
  return names
end

describe("bsi.ui.tree visible nodes", function()
  local tmp

  after_each(function()
    if tmp then
      vim.fn.delete(tmp, "rf")
      tmp = nil
    end
  end)

  it("lists unexpanded and empty directories outside review mode", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/packages/ai/src/index.ts")
    touch(tmp .. "/packages/agent/src/agent.ts")
    touch(tmp .. "/packages/tsconfig.json")
    vim.fn.mkdir(tmp .. "/empty", "p")
    touch(tmp .. "/README.md")

    local t = tree_mod.new({ root = tmp, numstat = silent_numstat() })
    local names = visible_names(t)

    assert.is_not_nil(names["packages"])
    assert.is_not_nil(names["empty"])
    assert.is_not_nil(names["README.md"])
  end)

  it("hides a directory once every file inside is marked reviewed", function()
    tmp = vim.fn.tempname()
    touch(tmp .. "/done/a.ts")
    touch(tmp .. "/todo/b.ts")

    local t = tree_mod.new({ root = tmp, numstat = silent_numstat() })
    for _, child in ipairs(t.state.root.children) do
      t:_load_directory(child)
      child.expanded = true
    end
    t._review = { hide = true, marks = { ["done/a.ts"] = true } }
    t._visible_dirty = true
    local names = visible_names(t)

    assert.is_nil(names["done"])
    assert.is_nil(names["a.ts"])
    assert.is_not_nil(names["todo"])
    assert.is_not_nil(names["b.ts"])
  end)
end)
