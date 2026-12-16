local M = {}

-- exported, so that we can use it in lsp overrides in after/lsp
M.capabilities = vim.tbl_deep_extend(
	"force",
	vim.lsp.protocol.make_client_capabilities(),
	require("cmp_nvim_lsp").default_capabilities({
		-- https://github.com/neovim/neovim/issues/30688
		insertReplaceSupport = false,
	})
)

vim.diagnostic.config({ virtual_text = { source = true } })
vim.lsp.on_type_formatting.enable()
vim.lsp.linked_editing_range.enable()
vim.lsp.inlay_hint.enable()
vim.lsp.codelens.enable()

-- lowest precedence config for all servers
vim.lsp.config('*', {
	capabilities = M.capabilities,
	root_markers = { '.git' } -- bit pointless, gets overridden pretty much every time
})

---@param client vim.lsp.Client
local function mapkeys(client, bufnr)
	local opts = { noremap = true, silent = true, buffer = bufnr }
	vim.keymap.set("n", "<leader>D", vim.lsp.buf.declaration, opts)
	vim.keymap.set("n", "<leader>d", vim.lsp.buf.definition, opts)
	vim.keymap.set("n", "<leader>lca", vim.lsp.buf.code_action, opts)
	vim.keymap.set("i", "<C-f>", vim.lsp.buf.code_action, opts)
	vim.keymap.set("v", "<C-f>", vim.lsp.buf.code_action, opts)
	vim.keymap.set("n", "K", vim.lsp.buf.hover, opts)
	vim.keymap.set("n", "<C-k>", vim.lsp.buf.signature_help, opts)
	vim.keymap.set("n", "<leader>rn", vim.lsp.buf.rename, opts)
	vim.keymap.set("n", "[d", function()
		vim.diagnostic.jump({ count = -1 })
	end, opts)
	vim.keymap.set("n", "]d", function()
		vim.diagnostic.jump({ count = 1 })
	end, opts)
	vim.keymap.set("n", "<leader>ldl", vim.diagnostic.open_float, opts)
	vim.keymap.set("n", "<leader>la", vim.diagnostic.setloclist, opts)

	local pickers = require("telescope.builtin")
	vim.keymap.set("n", "<leader>li", pickers.lsp_implementations, opts)
	vim.keymap.set("n", "<leader>lr", pickers.lsp_references, opts)

	-- TODO: this is shit, but the merge semantics for any of the lsp things
	-- only overwrite completely, we can't add to them.
	-- fixup when https://github.com/neovim/neovim/issues/33577 has a solution

	if client.name == "clangd" then
		vim.keymap.set("n", "<leader>ga", vim.cmd.LspClangdSwitchSourceHeader, opts)
	end
end

local lsp_au = vim.api.nvim_create_augroup("rpb.lsp", {})

---@param client vim.lsp.Client
local function fixup_ts(client, bufnr)
	-- disable tsserver formatting done via null-ls
	client.server_capabilities.documentFormattingProvider = false
	client.server_capabilities.documentRangeFormattingProvider = false
	-- client.server_capabilities.documentOnTypeFormattingProvider = false
end

M.on_attach = function(client, bufnr)
	require("lsp_signature").on_attach({
		hint_prefix = "",
		hint_enable = false,
		floating_window = true,
		doc_lines = 0,
		zindex = 50 -- bottom of other things
	})

	-- TODO: this is shit, but the merge semantics for any of the lsp things
	-- only overwrite completely, we can't add to them.
	-- fixup when https://github.com/neovim/neovim/issues/33577 has a solution

	if client.name == "volar" then
		client.server_capabilities.documentFormattingProvider = false
		client.server_capabilities.documentRangeFormattingProvider = false
	end

	if client.name == "ts_ls" then
		fixup_ts(client, bufnr)
	end

	if client.name == "clangd" then
		-- clangd somehow sends bogus requests, which mess with snippet expansion of cmp
		-- so for now we disable it
		vim.lsp.on_type_formatting.enable(false, { client_id = client.id })
	end

	if client:supports_method('textDocument/formatting') then
		vim.api.nvim_create_autocmd('BufWritePre', {
			group = lsp_au,
			buffer = bufnr,
			callback = function()
				vim.lsp.buf.format({
					filter = function(client_)
						return client_.name ~= "ts_ls"
					end,
					bufnr = bufnr,
					id = client.id,
					timeout_ms = nil,
				})
			end,
		})
	end

	mapkeys(client, bufnr)

	-- TODO: enable nvim native completion
	-- Enable auto-completion. Note: Use CTRL-Y to select an item. |complete_CTRL-Y|

	if client:supports_method('textDocument/completion') then
		-- Optional: trigger autocompletion on EVERY keypress. May be slow!
		-- local chars = {}; for i = 32, 126 do table.insert(chars, string.char(i)) end
		-- client.server_capabilities.completionProvider.triggerCharacters = chars

		vim.lsp.completion.enable(true, client.id, bufnr, { autotrigger = false })
	end
end

vim.api.nvim_create_autocmd('LspAttach', {
	group = lsp_au,
	callback = function(args)
		local client = assert(vim.lsp.get_client_by_id(args.data.client_id))
		M.on_attach(client, args.buf)
	end,
})


vim.lsp.enable({
	"volar",
	"lua_ls",
	"html",
	"tinymist",
	"clangd",
	"pylsp",
	"texlab",
	"gopls",
	"bashls",
	"cssls",
	"eslint",
	"mesonlsp",
	"ts_ls",
	"angularls",
	"rust_analyzer",
})

vim.filetype.add({
	extension = {
		gohtml = "gohtml.html",
	},
})

vim.api.nvim_create_autocmd("BufWritePre", {
	group = lsp_au,
	pattern = { "*.js", "*.ts", "*.vue" },
	command = "LspEslintFixAll",
})

vim.api.nvim_create_autocmd("BufWritePre", {
	group = lsp_au,
	pattern = { "*.go" },
	callback = function(ev)
		local gopls = vim.lsp.get_clients({
			bufnr = ev.buf,
			name = 'gopls',
		})[1]
		if gopls == nil then
			return
		end
		local encoding = gopls.offset_encoding
		local params = vim.lsp.util.make_range_params(0, encoding)
		params.context = { only = { "source.organizeImports" } }
		-- buf_request_sync defaults to a 1000ms timeout. Depending on your
		-- machine and codebase, you may want longer. Add an additional
		-- argument after params if you find that you have to write the file
		-- twice for changes to be saved.
		-- E.g., vim.lsp.buf_request_sync(0, "textDocument/codeAction", params, 3000)
		local result = vim.lsp.buf_request_sync(ev.buf, "textDocument/codeAction", params)
		for cid, res in pairs(result or {}) do
			for _, r in pairs(res.result or {}) do
				if r.edit then
					local enc = (vim.lsp.get_client_by_id(cid) or {}).offset_encoding or "utf-16"
					vim.lsp.util.apply_workspace_edit(r.edit, enc)
				end
			end
		end
		vim.lsp.buf.format({ async = false })
	end,
})

-- this seems roundabout, but passing the position
-- doesn't work with normal LSP, so nvim cheats
-- in the TexlabBuild command.
-- Hence prefer that over build.onSave = true
vim.api.nvim_create_autocmd("BufWritePost", {
	group = lsp_au,
	pattern = { '*.tex', '*.plaintex', '*.bib' },
	command = "LspTexlabBuild",
})

-- java lsp uses it...
M.lsp_default_options = {
	on_attach = M.on_attach,
	capabilities = M.capabilities,
}


return M
