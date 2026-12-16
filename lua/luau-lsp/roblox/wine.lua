local PATH_CACHE_LIMIT = 50000
local config = require "luau-lsp.config"
local log = require "luau-lsp.log"

local M = {}

local plugin_config = config.get().plugin
local sep = package.config:sub(1, 1) -- will probably always be "/" but in the off chance that its "\\" we got this here

M.is_wine = type(plugin_config.wine_prefix) == "string"

---@type string
local wine_prefix = vim.uv.fs_realpath(plugin_config.wine_prefix)

---@type table<string, string?>
local linux_path_cache = {}
local linux_path_cache_size = 0

---@type table<string, string>
local wine_path_cache = {}
local wine_path_cache_size = 0

---@param byte integer?
---@return boolean
local function is_drive_letter(byte)
  return byte ~= nil and ((byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122))
end

---@param path string
---@return string
function M.to_linux_path(path)
  if not M.is_wine then
    return path
  end

  if wine_path_cache[path] then
    return wine_path_cache[path]
  end

  if wine_path_cache_size >= PATH_CACHE_LIMIT then
    wine_path_cache = {}
    wine_path_cache_size = 0
  end

  local drive_letter = path:sub(1, 2):lower()
  local rest_of_path = path:sub(4, -1)

  local rest_of_path_unix = table.concat(vim.split(rest_of_path, "\\"), "/")
  local unix_path = vim.fs.joinpath(wine_prefix, "dosdevices", drive_letter, rest_of_path_unix)
  local final_path = vim.uv.fs_realpath(unix_path)
  if type(final_path) ~= "string" then
    final_path = unix_path
    -- if for some reason realpath returns nil, use the symlinked path. some stuff will not work properly (such as automatically updating fields for modulescripts, if a symlink path is used any updates will now show up until you restart nvim. speaking from experience.) but its better than just throwing an error.
    log.warn("Failed to get realpath for %s", unix_path) -- we'll still warn the user though.
  end

  wine_path_cache[path] = final_path
  wine_path_cache_size = wine_path_cache_size + 1

  return final_path
end

---@param path string
---@return string
function M.to_wine_path(path)
  if not M.is_wine then
    return path
  end

  if linux_path_cache[path] then
    return linux_path_cache[path]
  end

  if linux_path_cache_size >= PATH_CACHE_LIMIT then
    linux_path_cache_size = 0
    linux_path_cache = {}
  end

  local real_path = vim.uv.fs_realpath(path)
  local dos_devices = vim.fs.joinpath(wine_prefix, "dosdevices")

  local best_guess = nil
  local wine_path = nil
  local best_length = 0

  for name, filetype, err in vim.fs.dir(dos_devices, { err = true }) do
    if err then
      log.error("Failed to scan directory %s: %s", tostring(name), err)
      goto continue
    end

    if filetype ~= "link" or name:len() > 2 or is_drive_letter(name:byte(1, 1)) == false then
      goto continue
    end

    local destination = vim.uv.fs_realpath(vim.fs.joinpath(dos_devices, name))

    if type(destination) ~= "string" then
      goto continue
    end

    local matches = real_path == destination
        or vim.startswith(real_path, destination == sep and destination or destination .. sep)

    if matches and (type(best_guess) ~= "string" or destination:len() > best_length) then
      best_length = destination:len()
      best_guess = name:upper()
      local relative = vim.fs.relpath(destination, real_path)
      wine_path = (type(relative) == "string" and relative:len() > 0)
          and string.format("%s\\%s", best_guess, table.concat(vim.split(relative, "/"), "\\"))
          or string.format("%s\\", best_guess)
    end

    ::continue::
  end

  if type(best_guess) ~= "string" or type(wine_path) ~= "string" then
    log.error("Could not guess the wine file path for file %s and prefix %s", path, wine_prefix)
    return path
  end

  linux_path_cache[path] = wine_path
  linux_path_cache_size = linux_path_cache_size + 1

  return wine_path
end

return M
