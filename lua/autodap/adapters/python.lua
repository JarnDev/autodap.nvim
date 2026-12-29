local M = {}
local install = require('autodap.install')

-- The adapter function we installed, so a second setup() can tell its own
-- registration apart from one the user made.
local ours

-- A launch.json written for VS Code names no interpreter (VS Code asks the Python
-- extension), and debugpy would then run the program with its own, which has none
-- of the project's packages.
local function enrich_config(config, on_config)
  if config.request == 'launch' and not (config.python or config.pythonPath) then
    config = vim.deepcopy(config)
    local program = type(config.program) == 'string' and vim.fs.dirname(config.program) or nil
    config.pythonPath = M.resolve_python(config.cwd or program or vim.fn.getcwd(), require('autodap').config)
  end
  on_config(config)
end

local function adapter(cb)
  cb({
    type = 'executable',
    command = install.bin_path('python') or 'debugpy-adapter',
    enrich_config = enrich_config,
  })
end

-- Returns true when autodap owns the adapter, false when one was already
-- registered (by the user or mason-nvim-dap) and we left it alone.
function M.register(dap, _)
  -- VS Code renamed the type from `python` to `debugpy`; launch.json has either.
  dap.adapters.debugpy = dap.adapters.debugpy or adapter
  local current = dap.adapters.python
  if current ~= nil and current ~= ours then
    return false
  end
  ours = adapter
  dap.adapters.python = ours
  return true
end

-- Resolve the interpreter the debuggee should run under. Precedence, most
-- explicit first: an interpreter/venv pinned via `python.venv` in setup(), then
-- an active VIRTUAL_ENV, then the nearest virtualenv walking up (monorepo root
-- `.venv` included), then system python3. Exposed for the test runner to reuse.
local function resolve_python(root, cfg)
  local pinned = cfg and cfg.python and cfg.python.venv
  if type(pinned) == 'string' and pinned ~= '' and pinned ~= 'auto' then
    if vim.fn.executable(pinned) == 1 then
      return pinned -- a direct interpreter path
    end
    local py = pinned .. '/bin/python'
    if vim.fn.executable(py) == 1 then
      return py -- a venv directory
    end
    vim.notify(
      '[autodap] python.venv set to ' .. pinned .. ' but no interpreter found there',
      vim.log.levels.WARN
    )
  end

  local venv = vim.env.VIRTUAL_ENV
  if venv and venv ~= '' and vim.fn.executable(venv .. '/bin/python') == 1 then
    return venv .. '/bin/python'
  end
  local found = vim.fs.find({ '.venv', 'venv', 'env' }, {
    path = root,
    upward = true,
    type = 'directory',
    limit = math.huge,
  })
  for _, d in ipairs(found) do
    local py = d .. '/bin/python'
    if vim.fn.executable(py) == 1 then
      return py
    end
  end
  local sys = vim.fn.exepath('python3')
  return sys ~= '' and sys or 'python'
end

M.resolve_python = resolve_python

-- Whether the environment `py` belongs to has `package` installed.
function M.has_package(py, package)
  local env = vim.fs.dirname(vim.fs.dirname(py))
  return #vim.fn.glob(env .. '/lib/python*/site-packages/' .. package, true, true) > 0
end

-- Directory of the nearest manage.py walking up from `start`, or nil.
function M.django_root(start)
  local manage = vim.fs.find('manage.py', { path = start, upward = true, type = 'file' })[1]
  return manage and vim.fs.dirname(manage)
end

function M.django_config(root, name, args)
  return {
    type = 'python',
    request = 'launch',
    name = name,
    program = root .. '/manage.py',
    args = args,
    cwd = root,
    pythonPath = resolve_python(root, require('autodap').config),
    console = 'integratedTerminal',
    django = true,
    justMyCode = true,
  }
end

function M.configs(root, cfg, bufnr)
  local py = resolve_python(root, cfg)
  local configs = {
    {
      type = 'python',
      request = 'launch',
      name = 'Launch current file',
      program = '${file}',
      cwd = root,
      pythonPath = py,
      console = 'integratedTerminal',
      justMyCode = true,
    },
    {
      type = 'python',
      request = 'launch',
      name = 'Launch current file (with args)',
      program = '${file}',
      cwd = root,
      pythonPath = py,
      console = 'integratedTerminal',
      justMyCode = true,
      args = function()
        return vim.split(vim.fn.input('Args: '), ' ', { trimempty = true })
      end,
    },
    {
      type = 'python',
      request = 'attach',
      name = 'Attach (localhost:5678)',
      connect = { host = '127.0.0.1', port = 5678 },
    },
  }
  -- App files use relative imports and need settings, so in a Django project they
  -- run through manage.py rather than as the current file.
  local name = vim.api.nvim_buf_get_name(bufnr or 0)
  local django = M.django_root(name ~= '' and vim.fs.dirname(name) or root)
  if django then
    -- --noreload: the reloader serves from a child process, away from the breakpoints
    table.insert(configs, 1, M.django_config(django, 'Django: runserver', { 'runserver', '--noreload' }))
    table.insert(configs, 2, M.django_config(django, 'Django: all tests', { 'test' }))
  end
  return configs
end

return M
