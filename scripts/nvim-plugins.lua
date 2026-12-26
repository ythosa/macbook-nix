local restore = vim.env.MACBOOK_NIX_NVIM_ACTION == "restore"
local path = vim.fn.stdpath "config" .. "/lazy-lock.json"
local pins = vim.fn.filereadable(path) == 1 and vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
assert(not restore or pins, "Cannot restore Neovim plugins without lazy-lock.json")

-- Ordinary setup preserves existing plugins. Only the explicit update checks every pin.
local function mismatches()
    local names = {}
    if pins then
        for _, plugin in ipairs(require("lazy").plugins()) do
            local name = plugin.name
            if pins[name] and (restore or plugin._.cloned) then
                local info = require("lazy.manage.git").info(plugin.dir)
                if not info or info.commit ~= pins[name].commit then
                    table.insert(names, name)
                end
            end
        end
    end
    return names
end

local opts = { wait = true, show = false, clear = false, lockfile = true }
if restore then
    opts.plugins = mismatches()
    if #opts.plugins > 0 then
        require("lazy").restore(opts)
    end
else
    require("lazy").install(opts)
end
assert(
    vim.v.errmsg == "" and not require("lazy.manage.checker").has_errors(),
    "Neovim plugin installation failed: " .. vim.v.errmsg
)
local failed = mismatches()
assert(#failed == 0, "Neovim plugins differ from lazy-lock.json: " .. table.concat(failed, ", "))
