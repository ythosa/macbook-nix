local action = arg[1]
local config = vim.fn.stdpath "config"
local lockfile = config .. "/lazy-lock.json"
local scratch = vim.fn.tempname()
local pending = vim.fn.stdpath "state" .. "/lazy/pending-checkouts.json"

local function read_json(path)
    if vim.fn.filereadable(path) == 0 then
        return {}
    end

    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
end

-- Older configs may install plugins during startup and rewrite the lockfile.
if vim.fn.filereadable(lockfile) == 1 then
    assert(vim.uv.fs_copyfile(lockfile, scratch))
end

local pins = read_json(scratch)
local retries = read_json(pending)
local missing = {}

if action == "install" then
    local root = vim.fn.stdpath "data" .. "/lazy/"

    for name in pairs(pins) do
        local dir = root .. name
        missing[name] = not vim.uv.fs_stat(dir) or vim.fn.filereadable(dir .. ".cloning") == 1
    end
else
    assert(not vim.tbl_isempty(pins), "Cannot restore Neovim plugins without lazy-lock.json")
end

vim.api.nvim_create_autocmd("User", {
    pattern = { "LazyInstallPre", "LazyRestorePre" },
    callback = function()
        local options = require("lazy.core.config").options

        options.headless.process = false
        options.lockfile = scratch
    end,
})

-- Neovim disables plugin loading in script mode.
vim.o.loadplugins = true
dofile(config .. "/init.lua")

local lazy = require "lazy"
local git = require "lazy.manage.git"

local function revision(plugin)
    return (git.info(plugin.dir) or {}).commit
end

local function needs_restore(plugin)
    local pin = pins[plugin.name]
    if not pin then
        return false
    end

    local current = revision(plugin)
    local retry = current and retries[plugin.dir] == current

    return current ~= pin.commit and (action ~= "install" or missing[plugin.name] or retry)
end

local function restore(plugins)
    local names = {}

    for _, plugin in ipairs(plugins) do
        assert(git.get_origin(plugin.dir) == plugin.url, "Unexpected plugin origin: " .. plugin.name)

        -- A startup install may have replaced Lazy's in-memory target.
        require("lazy.manage.lock").get(plugin).commit = pins[plugin.name].commit
        table.insert(names, plugin.name)
    end

    lazy.restore { plugins = names, wait = true, show = false, clear = false }
end

local function verify(plugins)
    local failed, incomplete = {}, {}

    for _, plugin in ipairs(plugins) do
        table.insert(failed, plugin.name)
        incomplete[plugin.dir] = revision(plugin)
    end

    -- Retry failed checkouts only until the user selects a different revision.
    if action == "install" and not vim.tbl_isempty(incomplete) then
        vim.fn.mkdir(vim.fs.dirname(pending), "p")
        assert(vim.fn.writefile({ vim.json.encode(incomplete) }, pending) == 0)
    elseif #failed == 0 and vim.uv.fs_stat(pending) then
        assert(vim.uv.fs_unlink(pending))
    end

    assert(#failed == 0, "Neovim plugins differ from lazy-lock.json: " .. table.concat(failed, ", "))
    assert(vim.v.errmsg == "", vim.v.errmsg)
    assert(not require("lazy.manage.checker").has_errors(), "Neovim plugin installation failed")
end

if action == "install" then
    lazy.install { wait = true, show = false, clear = false, lockfile = true }
end

local changed = vim.tbl_filter(needs_restore, lazy.plugins())
if #changed > 0 and action ~= "update-parsers" then
    restore(changed)
    changed = vim.tbl_filter(needs_restore, lazy.plugins())
end

verify(changed)

if action ~= "restore" and vim.fn.exists ":TSInstallConfigured" == 2 then
    vim.cmd.TSInstallConfigured { bang = action == "update-parsers" }
end
