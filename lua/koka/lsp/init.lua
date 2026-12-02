---@mod koka.lsp
---@brief [[
---LSP integration for Koka
---@brief ]]

local config = require('koka.config.internal')
local project = require('koka.project')
local lsp_helpers = require('koka.lsp.helpers')

local koka_ui = require('koka.ui')

local M = {}

---@class koka.lsp.StartConfig: koka.lsp.ClientConfig
---@field root_dir string | nil
---@field cmd string[]
---@field name string
---@field filetypes string[]
---@field handlers lsp.Handler[]
---@field on_init function
---@field on_attach function
---@field on_exit function

---Start LSP client for the current buffer
---
---@param bufnr? number The buffer number (optional), default to the current buffer
M.start = function(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local kk_config = vim.lsp.config[lsp_helpers.koka_client_name] or {}
  ---@type koka.lsp.StartConfig
  local lsp_start_config = vim.tbl_deep_extend('force', config.lsp, kk_config) --[[@as koka.lsp.StartConfig]]

  project.get_resolved_config(bufname, function(project_config)
    -- Normalize paths for consistent comparison
    local normalized_cwd = vim.fs.normalize(project_config.cwd or vim.fs.dirname(bufname))
    lsp_start_config.root_dir = normalized_cwd
    lsp_start_config.settings = type(lsp_start_config.settings) == 'function'
        and lsp_start_config.settings(normalized_cwd)
      or lsp_start_config.settings
    lsp_start_config.cmd = lsp_helpers.get_lsp_cmd(project_config)
    lsp_start_config.name = lsp_helpers.koka_client_name
    lsp_start_config.filetypes = { 'koka' }

    -- Wire user on_attach without double-calling config.lsp.on_attach
    local user_on_attach = kk_config.on_attach
    lsp_start_config.on_attach = function(client, buf)
      if user_on_attach then
        user_on_attach(client, buf)
      end
      config.lsp.on_attach(client, buf)
    end

    -- Check if client is already running
    local clients = lsp_helpers.get_active_lsp_clients()
    for _, client in ipairs(clients) do
      local client_root_dir = vim.fs.normalize(client.config.root_dir or '')
      if client_root_dir == normalized_cwd then
        -- Client already running for this project
        vim.lsp.buf_attach_client(bufnr, client.id)
        return
      end
    end

    -- The Koka language server advertises semantic tokens but has no handler
    -- for textDocument/semanticTokens/full, so every request fails with
    -- -32601 and the server pops up an error message. Drop the capability so
    -- Neovim never sends the request (highlighting comes from tree-sitter).
    local user_on_init = lsp_start_config.on_init
    lsp_start_config.on_init = function(client, init_result)
      client.server_capabilities.semanticTokensProvider = nil
      if type(user_on_init) == 'function' then
        return user_on_init(client, init_result)
      end
    end

    -- Start new LSP client
    local client_id = vim.lsp.start(lsp_start_config, { bufnr = bufnr })
    if not client_id then
      koka_ui.notify(
        [[
Failed to start Koka LSP server.
        ]],
        vim.log.levels.ERROR
      )
      return
    end
  end)
end

---Stop LSP client for the current buffer
---@param bufnr? number The buffer number (optional), default to the current buffer
M.stop = function(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local clients = lsp_helpers.get_active_lsp_clients(bufnr)

  for _, client in ipairs(clients) do
    client:stop()
  end
end

---Restart LSP client for the current buffer
---@param bufnr? number The buffer number (optional), default to the current buffer
M.restart = function(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local clients = lsp_helpers.get_active_lsp_clients(bufnr)

  if #clients == 0 then
    M.start(bufnr)
    return
  end

  -- Wait for all clients to detach before starting again
  local remaining = #clients
  local started = false

  local function start_once()
    if started then
      return
    end
    started = true
    vim.schedule(function()
      M.start(bufnr)
    end)
  end

  for _, client in ipairs(clients) do
    local on_exit = client.on_exit
    client.on_exit = function(...)
      if on_exit then
        on_exit(...)
      end
      remaining = remaining - 1
      if remaining == 0 then
        start_once()
      end
    end
    client:stop()
  end

  -- Safety net. If an on_exit never fires, start anyway.
  vim.defer_fn(start_once, 2000)
end

---Get LSP client status for the current buffer
---@param bufnr? number The buffer number (optional), default to the current buffer
---@return boolean is_running true if LSP client is running
M.get_status = function(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return lsp_helpers.has_client(bufnr)
end

return M
