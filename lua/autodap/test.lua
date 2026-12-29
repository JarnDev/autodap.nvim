-- Debug the test under the cursor: framework detection, nearest-test extraction,
-- and dap config generation for jest / vitest / pytest / Django's test runner.
local M = {}
local util = require('autodap.util')

-- ---- file classification ----------------------------------------------------

local function is_js_test_file(name)
  return name:match('%.test%.[jt]sx?$') ~= nil
    or name:match('%.spec%.[jt]sx?$') ~= nil
    or name:match('/__tests__/') ~= nil
end

local function is_py_test_file(name)
  local base = vim.fn.fnamemodify(name, ':t')
  return base:match('^test_.*%.py$') ~= nil or base:match('_test%.py$') ~= nil
end

-- Django's default pattern is `test*.py`, and `startapp` creates `tests.py`.
local function is_django_test_file(name)
  return vim.fn.fnamemodify(name, ':t'):match('^test.*%.py$') ~= nil
end

-- ---- node module resolution (hoist-aware) -----------------------------------

local function resolve_node_module(root, rel)
  local mods = vim.fs.find('node_modules', {
    path = root,
    upward = true,
    type = 'directory',
    limit = math.huge,
  })
  for _, nm in ipairs(mods) do
    local p = nm .. '/' .. rel
    if util.is_file(p) then
      return p
    end
  end
  return nil
end

-- ---- framework detection ----------------------------------------------------

local function has_dep(pkg, dep)
  if type(pkg) ~= 'table' then
    return false
  end
  for _, field in ipairs({ 'devDependencies', 'dependencies' }) do
    if type(pkg[field]) == 'table' and pkg[field][dep] then
      return true
    end
  end
  return false
end

local function has_config(root, patterns)
  for _, p in ipairs(patterns) do
    if #vim.fn.glob(root .. '/' .. p, false, true) > 0 then
      return true
    end
  end
  return false
end

-- Whether `root` itself configures pytest.
local function configures_pytest(root)
  if util.is_file(root .. '/pytest.ini') or util.is_file(root .. '/conftest.py') then
    return true
  end
  local sections = {
    ['pyproject.toml'] = '[tool.pytest',
    ['setup.cfg'] = '[tool:pytest]',
    ['tox.ini'] = '[pytest]',
  }
  for file, section in pairs(sections) do
    if util.is_file(root .. '/' .. file) then
      for _, line in ipairs(vim.fn.readfile(root .. '/' .. file)) do
        if vim.startswith(line, section) then
          return true
        end
      end
    end
  end
  return false
end

-- 'pytest' | 'django' | nil, plus the directory holding manage.py for Django. A
-- Django project counts as pytest when it configures it or has pytest-django.
local function py_framework(name, root)
  local python = require('autodap.adapters.python')
  local manage = python.django_root(vim.fs.dirname(name))
  if manage and is_django_test_file(name) then
    local py = python.resolve_python(root, require('autodap').config)
    if configures_pytest(root) or configures_pytest(manage) or python.has_package(py, 'pytest_django') then
      return 'pytest'
    end
    return 'django', manage
  end
  return is_py_test_file(name) and 'pytest' or nil
end

-- Returns 'jest' | 'vitest' | 'pytest' | 'django' | nil. For JS, the installed module
-- (resolved upward, so hoisted workspaces count) is the most reliable signal,
-- then package.json deps, then a config file.
function M.framework(bufnr, root)
  bufnr = bufnr or 0
  local ft = vim.bo[bufnr].filetype
  local name = vim.api.nvim_buf_get_name(bufnr)

  if ft == 'python' then
    return (py_framework(name, root))
  end

  if ft:match('^javascript') or ft:match('^typescript') then
    if not is_js_test_file(name) then
      return nil
    end
    local pkg = util.read_json(root .. '/package.json')
    if resolve_node_module(root, 'vitest/vitest.mjs')
      or has_dep(pkg, 'vitest')
      or has_config(root, { 'vitest.config.*', 'vitest.workspace.*' })
    then
      return 'vitest'
    end
    if resolve_node_module(root, 'jest/bin/jest.js')
      or has_dep(pkg, 'jest')
      or has_config(root, { 'jest.config.*' })
    then
      return 'jest'
    end
    return nil
  end

  return nil
end

-- ---- nearest test extraction ------------------------------------------------

-- Nearest it()/test()/describe() above the cursor. This is the fallback for
-- buffers with no treesitter parser (see autodap.ts for the primary path); it
-- handles modifiers like it.only / test.each, but it reads one line at a time,
-- so it knows nothing about nesting or about the enclosing suites. `path` holds
-- that single title in the shape autodap.ts emits, so the config builder below
-- does not have to care which resolver answered.
local function js_nearest(bufnr, cursor_row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor_row, false)
  for i = #lines, 1, -1 do
    local line = lines[i]
    for _, kw in ipairs({ 'it', 'test', 'describe' }) do
      local title = line:match('%f[%a]' .. kw .. "[%.%w]*%s*%(%s*['\"`]([^'\"`]+)")
      if title then
        return {
          title = title,
          kind = kw == 'describe' and 'suite' or 'test',
          path = { { { text = title, literal = true } } },
        }
      end
    end
  end
  return nil
end

-- Nearest `def test_*` above the cursor and its enclosing `class Test*`, as the
-- pytest node-id suffix `<Class>::<func>` (class omitted for module-level tests).
-- Same deal: the fallback for when there is no python parser.
local function py_nearest(bufnr, cursor_row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, cursor_row, false)
  local func_i, func, func_indent
  for i = #lines, 1, -1 do
    local indent, name = lines[i]:match('^(%s*)def%s+(test[%w_]*)')
    if name then
      func_i, func, func_indent = i, name, #indent
      break
    end
  end
  if not func then
    return nil
  end
  local cls
  for i = func_i - 1, 1, -1 do
    local indent, name = lines[i]:match('^(%s*)class%s+([%w_]+)')
    if name and #indent < func_indent then
      cls = name
      break
    end
  end
  return { suffix = (cls and (cls .. '::') or '') .. func, kind = 'test' }
end

-- Treesitter first; the regex scanner only when the buffer's language has no
-- parser. autodap.ts returns a language exactly when it was able to look, which
-- is what distinguishes "no test here" from "cannot tell".
local function nearest(bufnr, ft, cursor_row, cursor_col, opts)
  local near, lang = require('autodap.ts').nearest(bufnr, cursor_row, cursor_col, opts)
  if lang then
    return near
  end
  if ft == 'python' then
    return py_nearest(bufnr, cursor_row)
  end
  return js_nearest(bufnr, cursor_row)
end

-- Filetypes autodap can run a test from, and the treesitter language name to
-- suggest when the buffer has no parser for it.
local REGEX_LANG = {
  python = 'python',
  javascript = 'javascript',
  javascriptreact = 'javascript',
  ['javascript.jsx'] = 'javascript',
  typescript = 'typescript',
  typescriptreact = 'tsx',
  ['typescript.tsx'] = 'tsx',
}

-- Which resolver `config()` would use for this buffer, and the language to name
-- in the report: 'treesitter', <parser lang> when one is installed; 'regex',
-- <lang to install> when not; nil for buffers autodap runs no tests from.
function M.resolver(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local ft = vim.bo[bufnr].filetype
  if not REGEX_LANG[ft] then
    return nil
  end
  local lang = require('autodap.ts').lang(bufnr)
  if lang then
    return 'treesitter', lang
  end
  return 'regex', REGEX_LANG[ft]
end

-- ---- config building --------------------------------------------------------

-- jest's and vitest's -t is a regex; a title with (), [], ., etc. must be escaped
-- so it matches literally.
local function js_regex_escape(s)
  return (s:gsub('[%^%$%(%)%[%]%{%}%.%*%+%?%|%\\]', '\\%0'))
end

-- `-t` is matched against the *full* name — the enclosing describes plus the
-- test — but jest and vitest join those with different separators, so the parts
-- are stitched with `.*` rather than a guessed separator. Parts the source does
-- not pin down (a `${}` substitution, an `.each` placeholder) are `.*` too, so a
-- parametrised test still matches every row rather than nothing.
local function js_pattern(path)
  local segments = {}
  for _, parts in ipairs(path) do
    local out = {}
    for _, p in ipairs(parts) do
      out[#out + 1] = p.literal and js_regex_escape(p.text) or '.*'
    end
    segments[#segments + 1] = table.concat(out)
  end
  return table.concat(segments, '.*')
end

local function extra_args(fw)
  local ok, autodap = pcall(require, 'autodap')
  if not ok then
    return {}
  end
  local t = autodap.config and autodap.config.test
  return (t and t.extra_args and t.extra_args[fw]) or {}
end

-- Cursor position (1-based row, 0-based column) in the window showing `bufnr`.
-- "Under the cursor" only means something for a displayed buffer, so a hidden
-- buffer yields no test config. Windows in other tabpages count too, so
-- `:checkhealth` (which opens its own tab) can still report the test under your
-- cursor.
local function cursor_pos_for(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then
    win = vim.fn.win_findbuf(bufnr)[1]
  end
  if not win or win == -1 then
    return nil
  end
  local pos = vim.api.nvim_win_get_cursor(win)
  return pos[1], pos[2]
end

-- Build a dap config for the test under the cursor, or nil if there is none.
function M.config(bufnr)
  bufnr = (bufnr and bufnr ~= 0) and bufnr or vim.api.nvim_get_current_buf()
  local detect = require('autodap.detect')
  local file = vim.api.nvim_buf_get_name(bufnr)
  local ft = vim.bo[bufnr].filetype
  local cursor_row, cursor_col = cursor_pos_for(bufnr)
  if not cursor_row then
    return nil
  end

  if ft == 'python' then
    local root = detect.lang_root('python', vim.fs.dirname(file))
    local fw, manage = py_framework(file, root)
    if not fw then
      return nil
    end
    local near = nearest(bufnr, ft, cursor_row, cursor_col, { any_class = fw == 'django' })
    if not near then
      return nil
    end
    -- Django's runner only collects classes; a bare `def test_x` is pytest's.
    if fw == 'django' and (near.kind == 'suite' or near.suffix:find('::', 1, true)) then
      -- `manage.py test` takes a dotted path: app.tests.SomeTests.test_x
      local module = util.relpath(manage, file):gsub('%.py$', ''):gsub('/', '.')
      local cfg = require('autodap.adapters.python').django_config(
        manage,
        (near.kind == 'suite' and 'Debug suite: ' or 'Debug test: ') .. near.suffix,
        { 'test', module .. '.' .. near.suffix:gsub('::', '.') }
      )
      vim.list_extend(cfg.args, extra_args('django'))
      return cfg
    end
    local args = { util.relpath(root, file) .. '::' .. near.suffix }
    vim.list_extend(args, extra_args('pytest'))
    return {
      type = 'python',
      request = 'launch',
      name = (near.kind == 'suite' and 'Debug suite: ' or 'Debug test: ') .. near.suffix,
      module = 'pytest',
      args = args,
      cwd = root,
      pythonPath = require('autodap.adapters.python').resolve_python(root, require('autodap').config),
      console = 'integratedTerminal',
      justMyCode = false,
    }
  end

  if ft:match('^javascript') or ft:match('^typescript') then
    local root = detect.lang_root('node', vim.fs.dirname(file))
    local fw = M.framework(bufnr, root)
    if not fw then
      return nil
    end
    local near = nearest(bufnr, ft, cursor_row, cursor_col)
    if not near then
      return nil
    end
    local label = (near.kind == 'suite' and 'Debug suite: ' or 'Debug test: ') .. near.title
    local pattern = js_pattern(near.path)
    if fw == 'jest' then
      local args = { file, '-t', pattern, '--runInBand' }
      vim.list_extend(args, extra_args('jest'))
      return {
        type = 'pwa-node',
        request = 'launch',
        name = label,
        program = resolve_node_module(root, 'jest/bin/jest.js')
          or (root .. '/node_modules/jest/bin/jest.js'),
        args = args,
        cwd = root,
        console = 'integratedTerminal',
        sourceMaps = true,
        skipFiles = { '<node_internals>/**' },
      }
    end
    -- vitest
    local args = { 'run', file, '-t', pattern }
    vim.list_extend(args, extra_args('vitest'))
    return {
      type = 'pwa-node',
      request = 'launch',
      name = label,
      program = resolve_node_module(root, 'vitest/vitest.mjs')
        or (root .. '/node_modules/vitest/vitest.mjs'),
      args = args,
      cwd = root,
      console = 'integratedTerminal',
      sourceMaps = true,
      skipFiles = { '<node_internals>/**' },
    }
  end

  return nil
end

return M
