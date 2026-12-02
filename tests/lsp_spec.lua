local helpers = require('tests.helpers')

---Load koka.lsp with a fresh module cache so `package.loaded['koka.project']`
---stubs set by a test take effect.
local function load_lsp()
  package.loaded['koka.lsp'] = nil
  return require('koka.lsp')
end

describe('koka.lsp', function()
  local lsp

  before_each(function()
    helpers.reset_mocks()
    lsp = load_lsp()
  end)

  describe('start', function()
    it('should start LSP client with correct config', function()
      local started_config = nil

      vim.lsp.start = function(config, _)
        started_config = config
        return 1
      end

      package.loaded['koka.project'] = {
        get_resolved_config = function(_, callback)
          callback {
            target = 'c',
            cwd = nil, -- No project root found
          }
        end,
      }

      lsp.start(0)

      assert.is_not_nil(started_config)
      assert(started_config ~= nil)
      -- Should fall back to buffer directory
      assert.is_string(started_config.root_dir)
    end)

    it('should drop semantic tokens capability and call user on_init', function()
      ---@type koka.lsp.StartConfig|nil
      local started_config = nil
      vim.lsp.start = function(config, _)
        started_config = config
        return 1
      end

      vim.lsp.get_clients = function(_)
        return {}
      end

      package.loaded['koka.project'] = {
        get_resolved_config = function(_, callback)
          callback {
            target = 'c',
            cwd = helpers.get_project_path('with-config'),
          }
        end,
      }

      local user_on_init_called = false
      vim.lsp.config.koka = {
        on_init = function(_, _)
          user_on_init_called = true
        end,
      }

      lsp.start(0)

      assert(started_config ~= nil)
      assert.is_function(started_config.on_init)

      local client = {
        server_capabilities = {
          semanticTokensProvider = { full = true },
          hoverProvider = true,
        },
      }
      started_config.on_init(client, {})

      assert.is_nil(client.server_capabilities.semanticTokensProvider)
      assert.is_true(client.server_capabilities.hoverProvider)
      assert.is_true(user_on_init_called)
    end)

    it('should call on_attach if configured', function()
      local on_attach_called = false
      local on_attach_client_id = nil
      local on_attach_bufnr = nil
      ---@type koka.lsp.StartConfig|nil
      local started_config = nil

      vim.lsp.config.koka = {
        on_attach = function(client, bufnr)
          on_attach_called = true
          on_attach_client_id = client.id
          on_attach_bufnr = bufnr
        end,
      }

      vim.lsp.start = function(config, _)
        started_config = config
        if type(config.on_attach) == 'function' then
          local client = {
            name = 'koka',
            id = 1,
          } --- [[ @as vim.lsp.Client ]]
          config.on_attach(client, 0) -- Mock client and bufnr
        end
        return 1
      end

      -- Mock no existing clients
      vim.lsp.get_clients = function(_)
        return {}
      end

      package.loaded['koka.project'] = {
        get_resolved_config = function(_, callback)
          callback {
            target = 'c',
            cwd = '/test/project',
            include_dirs = { 'lib' },
            compiler_args = { '--opt' },
          }
        end,
      }

      lsp.start(0)

      assert.is_not_nil(started_config)
      assert.equal('koka', started_config.name)
      assert.same({ 'koka' }, started_config.filetypes)
      assert.equal('/test/project', started_config.root_dir)
      assert.is_not_nil(started_config.cmd and table.concat(started_config.cmd, ' '):find('koka', 1, true))
      assert.is_not_nil(started_config.cmd and table.concat(started_config.cmd, ' '):find('--language-server', 1, true))
      assert.is_true(on_attach_called)
      assert.equal(1, on_attach_client_id)
      assert.equal(0, on_attach_bufnr)
    end)
  end)

  describe('stop', function()
    it('should stop active clients for buffer', function()
      local stopped_clients = {}

      vim.lsp.get_clients = function(opts)
        if opts and opts.name == 'koka' and opts.bufnr == 0 then
          return {
            {
              id = 1,
              stop = function(self)
                table.insert(stopped_clients, self.id)
              end,
            },
            {
              id = 2,
              stop = function(self)
                table.insert(stopped_clients, self.id)
              end,
            },
          }
        end
        return {}
      end

      lsp.stop(0)

      assert.same({ 1, 2 }, stopped_clients)
    end)
  end)

  describe('restart', function()
    it('should stop then start client', function()
      local stopped = false
      local started = false
      vim.lsp.get_clients = function(_)
        if not stopped then
          return {
            {
              id = 1,
              stop = function(self)
                stopped = true
                if self.on_exit then
                  self.on_exit()
                end
              end,
            },
          }
        end
        return {}
      end

      vim.lsp.start = function(_, _)
        started = true
        return 1
      end

      package.loaded['koka.project'] = {
        get_resolved_config = function(_, callback)
          callback {
            target = 'c',
            cwd = '/test/project',
          }
        end,
      }

      lsp.restart(0)

      assert.is_true(stopped)
      assert.is_true(started)
    end)
  end)
end)
