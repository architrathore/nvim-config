local M = {}

local host_type_file = "/pay/conf/host_type"

local function sorted_matches(base, pattern)
    local matches = vim.fn.globpath(base, pattern, false, true)
    if not matches or vim.tbl_isempty(matches) then
        return {}
    end

    table.sort(matches)
    return matches
end

function M.get_host_type()
    if vim.fn.filereadable(host_type_file) ~= 1 then
        return nil
    end

    local ok, lines = pcall(vim.fn.readfile, host_type_file)
    if not ok or not lines or #lines == 0 then
        return nil
    end

    local host_type = vim.trim(lines[1] or "")
    if host_type == "" then
        return nil
    end

    return host_type
end

function M.is_remote()
    return M.get_host_type() ~= nil
end

--- Resolve the local Zoolander checkout across laptop and remote layouts.
--- @return string|nil
function M.find_root()
    local candidates = {
        vim.fn.expand("~/stripe/mint/zoolander"),
        vim.fn.expand("~/stripe/zoolander"),
        "/pay/src/zoolander",
    }

    for _, dir in ipairs(candidates) do
        if vim.fn.isdirectory(dir) == 1 and vim.fn.filereadable(dir .. "/WORKSPACE") == 1 then
            return dir
        end
    end

    return nil
end

function M.find_universe_python(zoo_dir)
    zoo_dir = zoo_dir or M.find_root()
    if not zoo_dir then
        return nil
    end

    for _, python in ipairs(sorted_matches(zoo_dir, "py_universe_*/bin/python")) do
        if vim.fn.filereadable(python) == 1 then
            return python
        end
    end

    return nil
end

--- Pyrefly `workspace/configuration` response for the `python` section; the
--- same table minus the `python` wrapper is its `initializationOptions`.
--- @param python string|nil interpreter whose site-packages resolve imports
--- @return table
function M.pyrefly_settings(python)
    return {
        python = {
            pythonPath = python,
            analysis = { diagnosticMode = "openFilesOnly" },
        },
    }
end

--- Bazel target that fetches the pinned Pyrefly executable used by Bazel
--- `.typecheck` targets (see tools/build_rules/py/private/typecheck/README.md).
local pyrefly_target = "//tools/build_rules/py/private/typecheck:pyrefly"

--- Name of the external repository holding the pinned executable for this
--- host, matching tools/build_rules/py/pyrefly_repositories.bzl.
--- @return string|nil
local function pyrefly_repository()
    local uname = vim.uv.os_uname()
    local os_name = ({ Darwin = "macos", Linux = "linux" })[uname.sysname]
    local arch = ({ arm64 = "arm64", aarch64 = "arm64", x86_64 = "x86_64" })[uname.machine]
    if not os_name or not arch then
        return nil
    end
    return ("pyrefly_%s_%s"):format(os_name, arch)
end

--- @param output_base string
--- @return string|nil
local function pyrefly_path(output_base)
    local repository = pyrefly_repository()
    if not repository then
        return nil
    end
    return ("%s/external/%s/pyrefly"):format(output_base, repository)
end

--- Pinned executable path derived from the `bazel-<workspace>` convenience
--- symlink, without starting a Bazel server.
--- @param zoo_dir string
--- @return string|nil
function M.find_pyrefly(zoo_dir)
    local execroot = vim.fn.resolve(zoo_dir .. "/bazel-zoolander")
    local output_base = execroot:match("^(.*)/execroot/[^/]+$")
    local path = output_base and pyrefly_path(output_base)
    if path and vim.fn.executable(path) == 1 then
        return path
    end
    return nil
end

--- @param result vim.SystemCompleted
--- @return string
local function output_tail(result)
    local lines = vim.split(vim.trim((result.stderr or "") .. (result.stdout or "")), "\n")
    return table.concat(vim.list_slice(lines, math.max(1, #lines - 10)), "\n")
end

local pyrefly_waiters = nil

--- Resolve the pinned Pyrefly executable, fetching it through Bazel when the
--- output base doesn't have it yet (fresh box, `bazel clean --expunge`).
--- Concurrent callers share one fetch. `callback` runs on the main loop with
--- the path, or nil after the failure has been reported.
--- @param zoo_dir string
--- @param callback fun(path: string|nil)
function M.ensure_pyrefly(zoo_dir, callback)
    local path = M.find_pyrefly(zoo_dir)
    if path then
        callback(path)
        return
    end
    if pyrefly_waiters then
        table.insert(pyrefly_waiters, callback)
        return
    end
    pyrefly_waiters = { callback }

    local function finish(resolved, err)
        local waiters = pyrefly_waiters or {}
        pyrefly_waiters = nil
        if err then
            vim.notify("pyrefly: " .. err, vim.log.levels.ERROR)
        else
            vim.notify("pyrefly: using " .. resolved, vim.log.levels.INFO)
        end
        for _, waiter in ipairs(waiters) do
            waiter(resolved)
        end
    end

    if vim.fn.executable("bazel") ~= 1 then
        finish(nil, "bazel not on PATH; cannot fetch " .. pyrefly_target)
        return
    end
    if not pyrefly_repository() then
        finish(nil, "no pinned Pyrefly executable for this platform")
        return
    end

    vim.notify("pyrefly: fetching pinned executable via bazel build " .. pyrefly_target, vim.log.levels.INFO)
    vim.system({ "bazel", "build", pyrefly_target }, { cwd = zoo_dir, text = true }, function(build)
        if build.code ~= 0 then
            vim.schedule(function()
                finish(nil, "bazel build " .. pyrefly_target .. " failed:\n" .. output_tail(build))
            end)
            return
        end
        vim.system({ "bazel", "info", "output_base" }, { cwd = zoo_dir, text = true }, function(info)
            vim.schedule(function()
                if info.code ~= 0 then
                    finish(nil, "bazel info output_base failed:\n" .. output_tail(info))
                    return
                end
                local built = pyrefly_path(vim.trim(info.stdout))
                if not built or vim.fn.executable(built) ~= 1 then
                    finish(nil, "bazel build succeeded but " .. tostring(built) .. " is not executable")
                    return
                end
                finish(built)
            end)
        end)
    end)
end

return M
