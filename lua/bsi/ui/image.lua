local M = {}

local extensions = {
  png = true,
  jpg = true,
  jpeg = true,
  gif = true,
  webp = true,
  avif = true,
}

local function same_file(a, b)
  if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then
    return false
  end
  return vim.fn.resolve(vim.fn.fnamemodify(a, ":p")) == vim.fn.resolve(vim.fn.fnamemodify(b, ":p"))
end

function M.is_image(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local ext = path:match("%.([^%.\\/]+)$")
  if not ext then
    return false
  end
  return extensions[ext:lower()] == true
end

local function ensure()
  if M._api then
    return M._api
  end
  if not vim.g.bsi_image_ready then
    local ok = pcall(require, "plugin.image")
    if not ok then
      return nil
    end
    vim.g.bsi_image_ready = true
  end
  local ok, image = pcall(require, "image")
  if not ok or type(image) ~= "table" or type(image.hijack_buffer) ~= "function" then
    return nil
  end
  return image
end

local function api()
  if M._api then
    return M._api
  end
  if not vim.g.bsi_image_ready then
    return nil
  end
  local ok, image = pcall(require, "image")
  if not ok or type(image) ~= "table" then
    return nil
  end
  return image
end

function M.clear(win, buf)
  local image = api()
  if not image or type(image.get_images) ~= "function" then
    return
  end
  if win and not vim.api.nvim_win_is_valid(win) then
    return
  end
  if buf and not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local ok, list = pcall(image.get_images, { window = win, buffer = buf })
  if not ok or type(list) ~= "table" then
    return
  end
  for _, img in ipairs(list) do
    if type(img.clear) == "function" then
      pcall(img.clear, img)
    end
  end
end

local function paint(image, path, win, buf)
  if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return false
  end
  if not same_file(vim.api.nvim_buf_get_name(buf), path) then
    return false
  end
  local ok, img = pcall(image.hijack_buffer, path, win, buf)
  return ok and img ~= nil
end

function M.place(path, win, buf)
  if not M.is_image(path) then
    return false
  end
  if not win or not buf then
    return false
  end
  if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(buf) then
    return false
  end
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return false
  end
  local image = ensure()
  if not image or type(image.from_file) ~= "function" then
    return false
  end
  M.clear(win, buf)
  local ok, img = pcall(image.from_file, path, {
    window = win,
    buffer = buf,
    x = 0,
    y = 0,
  })
  if not ok or type(img) ~= "table" or type(img.render) ~= "function" then
    return false
  end
  pcall(img.render, img)
  vim.schedule(function()
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      pcall(img.render, img)
    end
  end)
  return true
end

function M.show(path, win, buf)
  if not M.is_image(path) then
    return false
  end
  if not win or not buf then
    return false
  end
  local image = ensure()
  if not image then
    return false
  end
  local painted = paint(image, path, win, buf)
  vim.schedule(function()
    paint(image, path, win, buf)
  end)
  return painted
end

return M
