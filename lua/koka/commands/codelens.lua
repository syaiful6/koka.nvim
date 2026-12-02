---@mod koka.codelens
---@brief [[
---Code lens support for Koka runnable functions
---@brief ]]

local M = {}
local koka_cmd = require('koka.koka_cmd')
local koka_ui = require('koka.ui')
local koka_run = require('koka.run')
local treesitter = require('koka.treesitter')
local ns_id = vim.api.nvim_create_namespace('koka_codelens')

---Build the lens label for a runnable.
---@param runnable table
---@return string
local function lens_text(runnable)
  return string.format('▶ %s', runnable.name)
end
---Create code lens for runnable function
---@param runnable table
---@param bufnr number
---@return table codelens
local function create_codelens(runnable, bufnr)
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local text = lens_text(runnable)

  return {
    range = {
      start = {
        line = runnable.line,
        character = runnable.col,
      },
      ['end'] = {
        line = runnable.line,
        character = runnable.col + #runnable.name,
      },
    },
    command = {
      title = text,
      command = 'koka.run',
      arguments = {
        runnable.type,
        bufname,
        runnable.name,
      },
    },
  }
end

---Get code lenses for buffer
---@param bufnr number
---@return table[] codelenses
function M.get_codelenses(bufnr)
  local runnables = treesitter.find_runnables(bufnr)
  local codelenses = {}

  for _, runnable in ipairs(runnables) do
    table.insert(codelenses, create_codelens(runnable, bufnr))
  end

  return codelenses
end

---Handle koka.run command
---@param action_type string "run", "test", or "example"
---@param file_path string Path to the file containing the function
---@param func_name string Name of the function to run
function M.handle_run_command(action_type, file_path, func_name)
  local project = require('koka.project')
  local lsp_helpers = require('koka.lsp.helpers')
  local debugger = require('koka.debugger')
  -- Get current buffer for LSP client lookup
  local bufnr = vim.api.nvim_get_current_buf()
  local clients = lsp_helpers.get_active_lsp_clients(bufnr)

  if #clients == 0 then
    -- Fallback to direct compilation if no LSP client
    M._handle_run_command_fallback(action_type, file_path, func_name)
    return
  end

  local client = clients[1]
  -- Use get_resolved_config which provides defaults
  project.get_resolved_config(file_path, function(config)
    if func_name == 'main' then
      -- For main function, compile and run the entire program
      debugger.run_main(client, config, file_path)
    else
      -- For other functions, use the specific function compilation
      debugger.run_function(client, config, file_path, func_name)
    end
  end)
end

---Fallback handler when no LSP client is available
---@param action_type string "run", "test", or "example"
---@param file_path string Path to the file containing the function
---@param func_name string Name of the function to run
function M._handle_run_command_fallback(action_type, file_path, func_name)
  local project = require('koka.project')

  -- Use get_resolved_config which provides defaults
  project.get_resolved_config(file_path, function(config)
    local cmd = koka_cmd.build(config, {
      mode = '-e',
      file = file_path,
      main_entry = func_name ~= 'main' and func_name or nil,
    })

    -- Change to project directory
    local cwd = config.cwd or vim.fs.dirname(file_path)

    local title = string.format('Koka %s: %s', action_type, func_name)

    koka_run.run_term(cmd, cwd, title)
  end)
end

---Setup code lens for Koka buffers
function M.setup()
  -- Add LSP command for code lens
  local lsp_helpers = require('koka.lsp.helpers')

  vim.lsp.commands['koka.run'] = function(command, _)
    local args = command.arguments
    if args and #args >= 3 then
      M.handle_run_command(args[1], args[2], args[3])
    end
  end

  local group = vim.api.nvim_create_augroup('koka_codelens', { clear = true })

  -- The Koka language server does not provide textDocument/codeLens, so the
  -- plugin always draws its own lenses. Server lenses are enabled only when a
  -- client actually advertises codeLensProvider.
  vim.api.nvim_create_autocmd({ 'BufEnter', 'LspAttach', 'BufWritePost', 'InsertLeave' }, {
    group = group,
    pattern = '*.kk',
    callback = function(args)
      local bufnr = args.buf
      M.display_custom_codelenses(bufnr)
      for _, client in ipairs(lsp_helpers.get_active_lsp_clients(bufnr)) do
        if client.server_capabilities.codeLensProvider then
          vim.lsp.codelens.enable(true, { bufnr = bufnr })
          break
        end
      end
    end,
  })
end

---Display custom code lenses using virtual text (fallback when no LSP)
---@param bufnr number
function M.display_custom_codelenses(bufnr)
  vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)

  local runnables = treesitter.find_runnables(bufnr)
  for _, runnable in ipairs(runnables) do
    local text = lens_text(runnable)
    koka_ui.virt_text(bufnr, ns_id, runnable.line, runnable.col, text, 'Comment', 'eol')
  end
end

---Run function at cursor
function M.run_at_cursor()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line_nr = cursor[1] - 1 -- Convert to 0-indexed

  local runnables = treesitter.find_runnables(bufnr)
  for _, runnable in ipairs(runnables) do
    if runnable.line == line_nr then
      local bufname = vim.api.nvim_buf_get_name(bufnr)
      M.handle_run_command(runnable.type, bufname, runnable.name)
      return
    end
  end

  koka_ui.notify('No runnable function found at cursor', vim.log.levels.WARN)
end

return M
