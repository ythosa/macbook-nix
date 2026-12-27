-- Simulate an older config that installs during startup and rewrites Lazy's lockfile.
local config = vim.fn.stdpath "config"
local data = vim.fn.stdpath "data"
local lockfile = config .. "/lazy-lock.json"
local options = { lockfile = lockfile, headless = { process = true } }
local plugin = { name = "example", dir = data .. "/lazy/example", url = "https://example.invalid/plugin" }
local head = plugin.dir .. "/HEAD"
local target = { commit = "wanted" }

assert(config == vim.env.XDG_CONFIG_HOME .. "/nvim")
assert(data == vim.env.XDG_DATA_HOME .. "/nvim")
assert(vim.o.shadafile == "NONE")
assert(vim.o.loadplugins)

local function record(message)
    vim.fn.writefile({ message }, vim.env.PLUGIN_TEST_LOG, "a")
end

local function revision()
    return vim.fn.readfile(head)[1]
end

local function write_actual(action)
    vim.api.nvim_exec_autocmds("User", { pattern = action .. "Pre" })

    assert(not options.headless.process)
    assert(options.lockfile ~= lockfile)

    target.commit = revision()
    local contents = vim.json.encode { example = target }

    vim.fn.writefile({ contents }, options.lockfile)
end

package.loaded["lazy.core.config"] = { options = options }
package.loaded["lazy.manage.git"] = {
    info = function(dir)
        assert(dir == plugin.dir)
        return { commit = revision(), branch = vim.env.CHECKOUT_BRANCH or "main" }
    end,
    get_branch = function()
        return "main"
    end,
    ref = function(dir, remote, branch)
        assert(dir == plugin.dir and remote == "remotes/origin")
        return branch == "main" and "wrong" or "local commit"
    end,
    get_origin = function()
        return vim.env.PLUGIN_ORIGIN or plugin.url
    end,
}
package.loaded["lazy.manage.lock"] = {
    get = function()
        return target
    end,
}
package.loaded["lazy.manage.checker"] = {
    has_errors = function()
        return vim.env.TASK_FAILED == "1"
    end,
}

package.loaded.lazy = {
    plugins = function()
        return { plugin }
    end,
    install = function(opts)
        assert(opts.wait and opts.lockfile and not opts.show and not opts.clear)
        record "install"
    end,
    restore = function(opts)
        assert(opts.wait and not opts.show and not opts.clear)
        assert(vim.deep_equal(opts.plugins, { "example" }))
        assert(target.commit == "wanted", "stale target after startup installation")

        record "restore"

        if vim.env.INTERRUPT then
            error "restore interrupted"
        end

        if not vim.env.FAIL_CHECKOUT then
            vim.fn.writefile({ target.commit }, head)
        end

        write_actual "LazyRestore"
    end,
}

vim.api.nvim_create_user_command("TSInstallConfigured", function(args)
    record(args.bang and "update parsers" or "install parsers")

    if vim.env.FAIL_PARSERS then
        error "parser installation failed"
    end
end, { bang = true })

if vim.fn.filereadable(head) == 0 then
    vim.fn.mkdir(plugin.dir, "p")
    vim.fn.writefile({ vim.env.FAIL_CHECKOUT and "wrong" or "wanted" }, head)
end

write_actual "LazyInstall"

if vim.env.INTERRUPT_INIT then
    error "startup interrupted"
end
