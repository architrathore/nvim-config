local zoolander = require("config.zoolander")

--- Start pyrefly with the pinned executable Bazel `.typecheck` targets use, so
--- editor diagnostics match CI. On a fresh box the executable is fetched via
--- Bazel the first time a Python buffer opens.
--- @param server string
--- @param server_opts table opts passed through from LazyVim
--- @return boolean true to prevent LazyVim from applying its own setup
local function setup_pyrefly(server, server_opts)
    local zoo_dir = zoolander.find_root()
    if not zoo_dir then
        vim.notify("pyrefly: no Zoolander checkout found; not starting", vim.log.levels.WARN)
        return true
    end

    local function start(path)
        vim.lsp.config(
            server,
            vim.tbl_deep_extend("force", server_opts, {
                cmd = { path, "lsp" },
                root_markers = { "WORKSPACE", "pyrefly.toml", "pyproject.toml", ".git" },
                -- Resolve the universe at each (re)start: fresh boxes create it
                -- after Neovim may already be running. A venv picked through
                -- venv-selector is kept.
                before_init = function(params, config)
                    local python = vim.tbl_get(config, "settings", "python", "pythonPath")
                        or zoolander.find_universe_python(zoo_dir)
                    config.settings = zoolander.pyrefly_settings(python)
                    params.initializationOptions = config.settings.python
                end,
            })
        )
        vim.lsp.enable(server)
    end

    local path = zoolander.find_pyrefly(zoo_dir)
    if path then
        start(path)
        return true
    end

    vim.api.nvim_create_autocmd("FileType", {
        pattern = "python",
        once = true,
        callback = function()
            zoolander.ensure_pyrefly(zoo_dir, function(resolved)
                if resolved then
                    start(resolved)
                end
            end)
        end,
    })
    return true
end

--- Build the zlsp lspconfig definition for a given zoolander root.
--- Uses the dev/py zlsp wrapper which auto-resolves the correct
--- prebuilt binary (see RUN_PYTHON-586).
--- @param zoo_dir string
--- @return table lspconfig server definition
local function zlsp_config(zoo_dir)
    return {
        default_config = {
            cmd = {
                zoo_dir .. "/dev/py",
                "zlsp",
                "lsp",
                "--buildhelper=true",
                "--buildhelper-fully-managed-only=true",
                "--allowlists=" .. zoo_dir .. "/src/python/monolint/python/allowlist",
                "--allowlists=" .. zoo_dir .. "/tools/build_rules/py/private/ratchets",
                "--allowlists=" .. zoo_dir .. "/py",
                "--py-deps=" .. zoo_dir .. "/third_party/py",
                "--semantic-highlighting=true",
            },
            filetypes = { "bzl", "BUILD.bazel", "python" },
            root_dir = require("lspconfig.util").root_pattern("WORKSPACE"),
        },
    }
end

--- Register and setup the zlsp language server with lspconfig.
--- @param server_opts table opts passed through from LazyVim
--- @return boolean true to prevent LazyVim from applying its own setup
local function setup_zlsp(_, server_opts)
    local configs = require("lspconfig.configs")
    if not configs.zlsp then
        local zoo_dir = zoolander.find_root()
        if not zoo_dir then
            vim.notify("zlsp: could not find zoolander directory", vim.log.levels.WARN)
            return true
        end
        configs.zlsp = zlsp_config(zoo_dir)
    end

    require("lspconfig").zlsp.setup(vim.tbl_deep_extend("force", {}, server_opts))

    -- The FileType autocmd created by setup() won't fire for buffers that
    -- are already open. Re-trigger FileType on matching buffers so zlsp
    -- attaches immediately.
    vim.schedule(function()
        local filetypes = { python = true, bzl = true, ["BUILD.bazel"] = true }
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) and filetypes[vim.bo[buf].filetype] then
                vim.api.nvim_exec_autocmds("FileType", { buffer = buf })
            end
        end
    end)

    return true
end

return {
    {
        "neovim/nvim-lspconfig",
        ---@class PluginLspOpts
        opts = {
            servers = {
                pyrefly = { mason = false },
                -- Mason may still have ty installed; keep mason-lspconfig
                -- from auto-enabling it alongside pyrefly.
                ty = { enabled = false },
                zlsp = {},
                pyright = {
                    mason = false,
                    autostart = false,
                },
            },
            setup = {
                pyrefly = setup_pyrefly,
                zlsp = setup_zlsp,
            },
        },
    },
    {
        "stevearc/nvim-stripe-configs",
        url = "git@git.corp.stripe.com:stevearc/nvim-stripe-configs.git",
        dependencies = { "neovim/nvim-lspconfig" },
        enabled = zoolander.is_remote,
        config = function()
            vim.lsp.enable("stripe_sorbet")
        end,
    },
}
