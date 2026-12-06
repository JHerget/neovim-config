local M = {}

-- Do not guess compiler-dependent indices. Native-only, unconditional files
-- have an unambiguous source order; other layouts need a richer Xcode contract.
function M.discover(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "swift")
  if not ok then return nil, "Swift Tree-sitter parser is required (:TSInstall swift)" end
  local trees = parser:parse()
  if not trees or not trees[1] then return nil, "Cannot parse Swift buffer" end
  local blocks, problem = {}, nil
  local function walk(node)
    local kind = node:type()
    if kind == "directive" then
      local text = vim.treesitter.get_node_text(node, buf)
      if text:match("^#if%s") or text:match("^#elseif%s") then
        problem = "Conditional compilation makes preview indices ambiguous; use an unconditional preview file"
      end
    elseif kind == "inheritance_specifier" then
      if vim.treesitter.get_node_text(node, buf):match("%f[%w]PreviewProvider%f[%W]") then
        problem = "Files containing legacy PreviewProvider declarations are not supported yet"
      end
    elseif kind == "macro_invocation" then
      local name = node:named_child(0)
      if name and vim.treesitter.get_node_text(name, buf) == "Preview" then
        local expression = node
        while expression:parent() and expression:parent():type() == "call_expression" do
          expression = expression:parent()
        end
        local text = vim.treesitter.get_node_text(expression, buf)
        if expression:has_error() or not text:find("{", 1, true) then
          problem = "Incomplete #Preview block; fix Swift syntax before rendering"
        else
          local sr, sc, er, ec = expression:range()
          blocks[#blocks + 1] = { row = sr, col = sc, end_row = er, end_col = ec,
            text = text, label = text:match('^#Preview%s*%(%s*"([^"]*)"') }
        end
        return
      end
    end
    for child in node:iter_children() do walk(child) end
  end
  walk(trees[1]:root())
  if problem then return nil, problem end
  table.sort(blocks, function(a, b) return a.row < b.row or (a.row == b.row and a.col < b.col) end)
  for i, block in ipairs(blocks) do block.index = i - 1 end
  return blocks
end

function M.at_cursor(blocks, row, col)
  for _, block in ipairs(blocks) do
    if (row > block.row or row == block.row and col >= block.col)
      and (row < block.end_row or row == block.end_row and col < block.end_col) then
      return block
    end
  end
end

return M
