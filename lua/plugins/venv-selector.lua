local zoolander = require("config.zoolander")

--- Point running pyrefly clients at the selected venv. Pyrefly re-reads the
--- `python` section on `workspace/didChangeConfiguration`, so no restart.
local function pyrefly_venv_hook(venv_python, _, bufnr)
    if not venv_python or venv_python == "" then
        return 1
    end

    bufnr = bufnr or vim.api.nvim_get_current_buf()
    local settings = zoolander.pyrefly_settings(venv_python)
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr, name = "pyrefly" })) do
        client.config.settings = settings
        client.settings = settings
        client:notify("workspace/didChangeConfiguration", { settings = settings })
    end

    return 1
end

local function remote_searches()
    if not zoolander.is_remote() then
        return {}
    end

    local zoo_dir = zoolander.find_root()
    if not zoo_dir then
        return {}
    end

    return {
        zoolander_universes = {
            command = ("find '%s' -maxdepth 3 -path '%s/py_universe_*/bin/python' -print | sort"):format(zoo_dir, zoo_dir),
        },
    }
end

return {
    "linux-cultist/venv-selector.nvim",
    opts = function(_, opts)
        opts.hooks = { pyrefly_venv_hook }

        opts.search = vim.tbl_extend("force", opts.search or {}, {
            workspace = false,
            cwd = false,
        }, remote_searches())
    end,
}
