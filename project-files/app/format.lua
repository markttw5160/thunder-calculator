-- 输入区的排版：编辑中用一行文字，求值后的结果显示成教科书样子（分数、根号）。
local Math = require("app.math")
local Rend = require("app.render")

local M = {}
local function abs_local(x) return x < 0 and -x or x end

local FN_TEXT = {
  sqrt = "√", cbrt = "∛", sin = "sin", cos = "cos", tan = "tan",
  asin = "sin⁻¹", acos = "cos⁻¹", atan = "tan⁻¹", ln = "ln", lg = "lg",
}
-- 字体里没有上标负号（⁻）时，calc 会把上面三档换成 sin-1 这种 ASCII 写法
M.FN_ALT = {
  asin = "sin-1", acos = "cos-1", atan = "tan-1",
}
-- 手写习惯：乘 ×、除 ÷；字体缺这些字形时由 calc 换成 ASCII（见 M.SYM）
local OP_TEXT = { ["+"] = "+", ["-"] = "-", ["*"] = "×", ["/"] = "÷", ["^"] = "^", ["!"] = "!", ["sq"] = "²" }

-- 可替换符号：calc 在打开字体后按 measure 结果把缺字形的换成 ASCII
M.SYM = { mul = "×", div = "÷", sq = "²" }

local function op_char(c)
  if c == "*" then return M.SYM.mul end
  if c == "/" then return M.SYM.div end
  if c == "sq" then return M.SYM.sq end
  return OP_TEXT[c] or c
end

M.FN_TEXT = FN_TEXT
M.OP_TEXT = OP_TEXT

local function piece(t)
  if t.k == "num" then return t.text end
  if t.k == "fn" then return FN_TEXT[t.fn] or t.fn end
  if t.k == "op" then return op_char(t.c) end
  if t.k == "lp" then return "(" end
  if t.k == "rp" then return ")" end
  if t.k == "frac" then return "/" end
  -- 上次答案：算式里直接显示它的数字（t.disp），没有时退回 ANS
  if t.k == "ans" then return t.disp or "ANS" end
  return "-"
end
M.piece = piece

-- 字体里没有这个字形（量出来宽度为 0）时退回 ASCII 写法，保证算式不丢符号
local ASCII = { ["×"] = "*", ["÷"] = "/", ["²"] = "^2" }

function M.text_of(t, font)
  local s = piece(t)
  -- 字体里没有这个字形时宽度为 0：换成 ASCII 写法，保证符号不丢
  if font and font.measure and font:measure(s) == 0 then
    local alt = ASCII[s]
    if alt then return alt end
    -- 反三角函数：没有上标负号时写成 sin-1、cos-1、tan-1
    if t.k == "fn" and M.FN_ALT[t.fn] then return M.FN_ALT[t.fn] end
  end
  return s
end

function M.inline_width(tokens, font)
  local w = 0
  for _, t in ipairs(tokens) do w = w + font:measure(M.text_of(t, font)) end
  return w
end

-- 长算式只显示末尾：返回起始下标（1 起）
function M.window(tokens, font, max_w)
  local start, w = #tokens + 1, 0
  while start > 1 do
    local pw = font:measure(M.text_of(tokens[start - 1], font))
    if w + pw > max_w then break end
    w = w + pw
    start = start - 1
  end
  return start
end

function M.draw_inline(g, tokens, from, x, y, font, color)
  local cx = x
  for i = from, #tokens do
    local s = M.text_of(tokens[i], font)
    g:text(cx, y, s, { font = font, valign = "middle", color = color })
    cx = cx + font:measure(s)
  end
end

-- 求值结果 → 节点；返回 node, 是否精确
function M.result_node(value, prefer_exact, sig, err_text, grouping, dp)
  if not prefer_exact or not M.has_exact(value) then
    local s = M.decimal_text(value, sig, err_text, dp)
    if grouping then s = Math.group_digits(s) end
    return Rend.row({ Rend.text(s, "num") }), false
  end
  return M.result_node_raw(value, true, sig, err_text)
end

function M.grouped_text(value, sig, err, dp)
  if not value or not Math.valid(value) then return err or "错误" end
  return Math.group_digits(Math.dec(value, sig, dp, err))
end

-- 小数文本：优先固定位数，否则按有效数字
function M.decimal_text(value, sig, err, dp)
  return Math.dec(value, sig, dp, err)
end

function M.result_node_raw(value, prefer_exact, sig, err_text)
  if not value or not Math.valid(value) then
    return Rend.row({ Rend.text(err_text or "错误", "num") }), false
  end
  if prefer_exact then
    local node = Rend.exact(value)
    if node then return node, true end
  end
  return Rend.row({ Rend.text(Math.dec(value, sig, nil, err_text), "num") }), false
end

-- 结果里是否含开不尽的根号（2√2、√3/2 这类）
function M.is_radical(value)
  if not value or not value.r or value.r == 0 or value.n == nil then return false end
  return value.r ~= 1
end

function M.has_exact(value)
  return value ~= nil and value.r ~= nil and value.r ~= 0 and Rend.exact(value) ~= nil
end

-- 一行纯文本（历史记录、ANS 提示用）
function M.value_text(value, sig, err_text)
  return M.value_text_opt(value, sig, err_text, false)
end

function M.value_text_opt(value, sig, err_text, is_percent)
  if not value or not Math.valid(value) then return err_text or "错误" end
  local suffix = is_percent and "%" or ""
  if type(value.r) == "number" and value.r > 0 and type(value.n) == "number" and type(value.d) == "number" then
    local n, d, r, k = value.n, value.d, value.r, value.k or 0
    local out, inside = Math.sqrt_parts(r)
    if not out then return Math.dec(value, sig, nil, err_text) .. suffix end
    local coef = n * out
    if abs_local(coef) > 2000000000 then return Math.dec(value, sig, nil, err_text) .. suffix end
    local s
    if inside == 1 then s = tostring(coef)
    else
      local c = coef == 1 and "" or (coef == -1 and "-" or tostring(coef))
      s = c .. "√" .. inside
    end
    if k == 1 then s = s .. "π" elseif k ~= 0 then s = s .. "π" .. k end
    if d ~= 1 then
      -- 分母原样输出，不能再开方
      s = s .. "/" .. tostring(d)
    end
    return s .. suffix
  end
  return Math.dec(value, sig, nil, err_text) .. suffix
end

M.exact_node = Rend.exact

-- 算式 → 一行文本（存进 ctx.state）
function M.tokens_text(tokens)
  local out = {}
  for _, t in ipairs(tokens or {}) do
    if t.k == "ans" then
      -- 存档里一律写 ANS，显示文字和值另外存在 state 里，还原时再贴回去
      out[#out + 1] = "ANS"
    elseif t.k == "num" and not t.text:match("^%-?[%d%.]+$")
      and t.text ~= "π" and t.text ~= "e" then
      -- 显示用的数字可能带 √ / ⁄ 等符号，还原时解析不了：写成等价的小数
      out[#out + 1] = Math.dec(t.v, 10)
    else
      out[#out + 1] = piece(t)
    end
  end
  return table.concat(out)
end

-- 文本 → 记号（从 ctx.state 还原）：认数字、四则、括号、常用函数和 ANS
local FN_BY_TEXT = {
  ["sin⁻¹"] = "asin", ["cos⁻¹"] = "acos", ["tan⁻¹"] = "atan",
  ["sin-1"] = "asin", ["cos-1"] = "acos", ["tan-1"] = "atan",
  ["sin"] = "sin", ["cos"] = "cos", ["tan"] = "tan",
  ["ln"] = "ln", ["lg"] = "lg", ["√"] = "sqrt", ["∛"] = "cbrt",
}
local FN_ORDER = { "sin⁻¹", "cos⁻¹", "tan⁻¹", "sin-1", "cos-1", "tan-1",
  "sin", "cos", "tan", "ln", "lg", "√", "∛" }

function M.text_tokens(text)
  local out = {}
  if type(text) ~= "string" or text == "" then return out end
  local Parser = require("app.parser")

  -- 按 UTF-8 字符（而不是字节）拆开：÷ × π √ 都是多字节，按字节切会把它们切碎
  local ch = {}
  for _, cp in utf8.codes(text) do ch[#ch + 1] = utf8.char(cp) end
  local function at(i, s)
    local n = 0
    for _, cp in utf8.codes(s) do
      n = n + 1
      if ch[i + n - 1] ~= utf8.char(cp) then return false end
    end
    return true, n
  end

  local i, n = 1, #ch
  while i <= n do
    local c = ch[i]
    if c:find("[0-9.]") then
      local j = i
      while j <= n and ch[j]:find("[0-9.]") do j = j + 1 end
      local s = table.concat(ch, "", i, j - 1)
      out[#out + 1] = Parser.num(s, Math.from_text(s))
      i = j
    elseif c == "+" then out[#out + 1] = Parser.op("+") i = i + 1
    elseif c == "-" or c == "−" then out[#out + 1] = Parser.op("-") i = i + 1
    elseif c == "×" or c == "*" then out[#out + 1] = Parser.op("*") i = i + 1
    elseif c == "÷" or c == "/" then out[#out + 1] = Parser.op("/") i = i + 1
    elseif c == "^" then out[#out + 1] = Parser.op("^") i = i + 1
    elseif c == "!" then out[#out + 1] = Parser.op("!") i = i + 1
    elseif c == "(" then out[#out + 1] = Parser.lp() i = i + 1
    elseif c == ")" then out[#out + 1] = Parser.rp() i = i + 1
    elseif c == "⁄" then out[#out + 1] = Parser.frac() i = i + 1
    elseif c == "π" then out[#out + 1] = Parser.num("π", Math.ex(1, 1, 1, 1)) i = i + 1
    elseif at(i, "ANS") then out[#out + 1] = Parser.ans() i = i + 3
    elseif at(i, "²") then out[#out + 1] = Parser.op("sq") i = i + 1
    elseif c == "e" then out[#out + 1] = Parser.num("e", Math.num(math.exp(1))) i = i + 1
    else
      local matched = false
      for _, name in ipairs(FN_ORDER) do
        local ok, len = at(i, name)
        if ok then
          out[#out + 1] = Parser.fn(FN_BY_TEXT[name])
          i = i + len
          matched = true
          break
        end
      end
      if not matched then i = i + 1 end
    end
  end
  Parser.finalize_numbers(out)
  return out
end

return M
