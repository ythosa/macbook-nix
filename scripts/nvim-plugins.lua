-- Run before init.lua. Older configs can write the actual revisions back to
-- the checkout during startup, even when only some plugins were installed.
local path = vim.fn.stdpath "config" .. "/lazy-lock.json"
vim.api.nvim_create_autocmd("User", {
    pattern = { "LazyInstallPre", "LazyRestorePre" },
    callback = function()
        local options = require("lazy.core.config").options
        options.headless.process = false
        options.lockfile = vim.fn.tempname()
        if vim.fn.filereadable(path) == 1 then
            assert(vim.uv.fs_copyfile(path, options.lockfile))
        end
        require("lazy.manage.lock")._loaded = false
    end,
})

local restore = vim.env.MACBOOK_NIX_NVIM_ACTION == "restore"
local pins = vim.fn.filereadable(path) == 1 and vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
assert(not restore or pins, "Cannot restore Neovim plugins without lazy-lock.json")

-- A successful clone removes Lazy's .cloning marker before checkout. Remember
-- a failed pin only while that same checkout still points at the failed SHA.
local function mismatches(verify)
    local names = {}
    if not pins then
        return names
    end
    local git = require "lazy.manage.git"
    for _, plugin in ipairs(require("lazy").plugins()) do
        local pin = pins[plugin.name]
        if pin then
            local marker = plugin.dir .. "/.git/macbook-nix-pending"
            local pending = vim.fn.filereadable(marker) == 1 and vim.fn.readfile(marker)[1]
            local current = (git.info(plugin.dir) or {}).commit
            if pending and (pending ~= current or current == pin.commit) then
                assert(vim.uv.fs_unlink(marker))
                pending = nil
            end
            local cloned = verify and plugin._.cloned
            if current ~= pin.commit and (restore or pending or cloned) then
                if cloned and current then
                    assert(vim.fn.writefile({ current }, marker) == 0)
                end
                if not verify and plugin.url then
                    assert(git.get_origin(plugin.dir) == plugin.url, "Unexpected plugin origin: " .. plugin.name)
                end
                table.insert(names, plugin.name)
            end
        end
    end
    return names
end

-- The command line invokes this after the user's init.lua and startup plugins.
return function()
    local opts = { wait = true, show = false, clear = false, lockfile = true }
    if not restore then
        require("lazy").install(opts)
    end
    opts.plugins = mismatches()
    if #opts.plugins > 0 then
        require("lazy").restore(opts)
    end
    local failed = mismatches(true)
    assert(
        vim.v.errmsg == "" and not require("lazy.manage.checker").has_errors(),
        "Neovim plugin installation failed: " .. vim.v.errmsg
    )
    assert(#failed == 0, "Neovim plugins differ from lazy-lock.json: " .. table.concat(failed, ", "))
end
