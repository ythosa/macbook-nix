local action = arg[1]
local config = vim.fn.stdpath "config"
local lockfile = config .. "/lazy-lock.json"
local scratch = vim.fn.tempname()
local root = vim.fn.stdpath "data" .. "/lazy/"

-- Older configs may install plugins during startup and rewrite the lockfile.
local pins = {}
if vim.fn.filereadable(lockfile) == 1 then
    assert(vim.uv.fs_copyfile(lockfile, scratch))
    pins = vim.json.decode(table.concat(vim.fn.readfile(scratch), "\n"))
end

-- A clone loses Lazy's .cloning marker before checkout. Keep our own marker
-- beside the clone until its pinned revision has been verified.
local fresh = {}

local function begin_install()
    vim.fn.mkdir(root, "p")

    for name in pairs(pins) do
        local dir = root .. name
        local marker = dir .. ".pin-pending"
        local previous = dir .. "/.git/macbook-nix-pending"

        if not vim.uv.fs_stat(dir) or vim.uv.fs_stat(dir .. ".cloning") then
            fresh[name] = true
            assert(vim.fn.writefile({}, marker) == 0)
        elseif vim.fn.filereadable(previous) == 1 then
            assert(vim.uv.fs_rename(previous, marker))
        end
    end
end

if action == "install" then
    begin_install()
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

local function retry_checkout(plugin, info, marker)
    if fresh[plugin.name] or not info.commit then
        return true
    end

    local failed = vim.fn.readfile(marker)[1]
    if failed then
        return failed == info.commit
    end

    -- Startup stopped before we recorded a SHA. Resume only on the original branch tip.
    if not info.branch or info.branch ~= git.get_branch(plugin) then
        return false
    end

    return info.commit == git.ref(plugin.dir, "remotes/origin", info.branch)
end

local function select_plugin(plugin)
    if not pins[plugin.name] then
        return false
    end

    if action ~= "install" then
        return true
    end

    local marker = plugin.dir .. ".pin-pending"
    if vim.fn.filereadable(marker) == 0 then
        return false
    end

    local info = git.info(plugin.dir) or {}
    if not retry_checkout(plugin, info, marker) then
        return false
    end

    if info.commit and info.commit ~= pins[plugin.name].commit then
        local tmp = marker .. "." .. vim.fn.getpid()
        assert(vim.fn.writefile({ info.commit }, tmp) == 0)
        assert(vim.uv.fs_rename(tmp, marker))
    end

    return true
end

local function mismatched(plugin)
    local info = git.info(plugin.dir)

    return not info or info.commit ~= pins[plugin.name].commit
end

local function restore(plugins)
    local names = {}

    for _, plugin in ipairs(plugins) do
        assert(git.info(plugin.dir), "Neovim plugin clone failed: " .. plugin.name)
        assert(git.get_origin(plugin.dir) == plugin.url, "Unexpected plugin origin: " .. plugin.name)

        -- A startup install may have replaced Lazy's in-memory target.
        require("lazy.manage.lock").get(plugin).commit = pins[plugin.name].commit
        table.insert(names, plugin.name)
    end

    lazy.restore { plugins = names, wait = true, show = false, clear = false }
end

local function verify(plugins)
    local failed = {}

    for _, plugin in ipairs(plugins) do
        if mismatched(plugin) then
            table.insert(failed, plugin.name)
        end
    end

    assert(#failed == 0, "Neovim plugins differ from lazy-lock.json: " .. table.concat(failed, ", "))
    assert(vim.v.errmsg == "", vim.v.errmsg)
    assert(not require("lazy.manage.checker").has_errors(), "Neovim plugin installation failed")

    -- Lockfiles can also list disabled plugins that Lazy never installs.
    for name in pairs(pins) do
        local marker = root .. name .. ".pin-pending"
        if vim.uv.fs_stat(marker) then
            assert(vim.uv.fs_unlink(marker))
        end
    end
end

if action == "install" then
    lazy.install { wait = true, show = false, clear = false, lockfile = true }
end

local selected = vim.tbl_filter(select_plugin, lazy.plugins())
local changed = vim.tbl_filter(mismatched, selected)

if #changed > 0 and action ~= "update-parsers" then
    restore(changed)
end

verify(selected)

if action == "update-parsers" then
    assert(vim.fn.exists ":TSInstallConfigured" == 2, "Update the Neovim config to provide :TSInstallConfigured")
    vim.cmd.TSInstallConfigured { bang = true }
elseif action == "install" and vim.fn.exists ":TSInstallConfigured" == 2 then
    vim.cmd.TSInstallConfigured()
end
