-- 数学表达式引擎：记号、解析与求值。
-- 记号（最简单元）：
--   { k = "num",  text = "12.5", v = 值 }
--   { k = "op",   c = "+" | "-" | "*" | "/" | "^" | "!" | "sq" }     sq = x²
--   { k = "fn",   fn = "sqrt" | "sin" | ... }
--   { k = "lp" , f = "/" 表示前面是分数线 } / { k = "rp", f = "/" }
--   { k = "frac" }                                              a/b 排版用的分数线
--   { k = "ans" }
--   { k = "neg" }
-- 求值时先解析成语法树，再在 math.lua 的精确值上算。
local Math = require("app.math")

local M = {}

local P = {}

local function new_tok(k, extra)
  local t = extra or {}
  t.k = k
  return t
end

function M.num(text, v)
  return { k = "num", text = text, v = v }
end
function M.op(c) return { k = "op", c = c } end
function M.fn(fn) return { k = "fn", fn = fn } end
function M.lp() return { k = "lp" } end
function M.rp() return { k = "rp" } end
function M.frac() return { k = "frac" } end
function M.ans() return { k = "ans" } end
function M.neg() return { k = "neg" } end

function M.clone(tokens)
  local out = {}
  for i, t in ipairs(tokens) do
    local c = {}
    for a, b in pairs(t) do c[a] = b end
    out[i] = c
  end
  return out
end

-- 定义一个数字记号：自动合并：数字相邻就接着写，中间有小数点也只留一个。
function M.push_number(tokens, ch)
  local last = tokens[#tokens]
  if last and last.k == "num" and not last.final then
    if ch == "." and last.text:find("%.") then return false end
    last.text = (last.text == "0" and ch ~= ".") and ch or (last.text .. ch)
    last.v = Math.from_text(last.text)
    return true
  end
  tokens[#tokens + 1] = M.num(ch, Math.from_text(ch))
  return true
end

function M.finalize_numbers(tokens)
  for _, t in ipairs(tokens) do
    if t.k == "num" then t.final = true end
  end
end

-- ── 解析 ──────────────────────────────────────────────────────
local parse_expr, parse_term, parse_power, parse_postfix, parse_unary, parse_primary

parse_expr = function(s)
  local left = parse_term(s)
  while true do
    local t = s.toks[s.i]
    if t and t.k == "op" and (t.c == "+" or t.c == "-") then
      s.i = s.i + 1
      left = { n = "bin", c = t.c, a = left, b = parse_term(s) }
    else
      break
    end
  end
  return left
end

parse_term = function(s)
  local left = parse_unary(s)
  while true do
    local t = s.toks[s.i]
    if t and t.k == "op" and (t.c == "*" or t.c == "/") then
      s.i = s.i + 1
      left = { n = "bin", c = t.c, a = left, b = parse_unary(s) }
    elseif t and (t.k == "num" or t.k == "fn" or t.k == "lp" or t.k == "ans") then
      -- 隐式乘号：2π、3sin(30)、(1+2)(3+4)
      left = { n = "bin", c = "*", a = left, b = parse_power(s) }
    else
      break
    end
  end
  return left
end

parse_power = function(s)
  local base = parse_postfix(s)
  local t = s.toks[s.i]
  if t and t.k == "op" and t.c == "^" then
    s.i = s.i + 1
    return { n = "bin", c = "^", a = base, b = parse_unary(s) }
  end
  return base
end

parse_postfix = function(s)
  local node = parse_primary(s)
  while true do
    local t = s.toks[s.i]
    if t and t.k == "op" and (t.c == "!" or t.c == "sq") then
      s.i = s.i + 1
      node = { n = t.c == "!" and "fact" or "sq", a = node }
    else
      break
    end
  end
  return node
end

parse_unary = function(s)
  local t = s.toks[s.i]
  if t and t.k == "neg" then
    s.i = s.i + 1
    return { n = "neg", a = parse_unary(s) }
  end
  return parse_power(s)
end

parse_primary = function(s)
  local t = s.toks[s.i]
  if not t then
    s.empty = true
    return { n = "num", v = Math.int(0) }
  end
  if t.k == "num" then
    s.i = s.i + 1
    return { n = "num", v = t.v }
  end
  if t.k == "ans" then
    s.i = s.i + 1
    return { n = "ans", v = t.v }
  end
  if t.k == "lp" then
    s.i = s.i + 1
    if s.toks[s.i] and s.toks[s.i].k == "rp" then
      s.i = s.i + 1
      return { n = "num", v = Math.int(0) }
    end
    local inner = parse_expr(s)
    if s.toks[s.i] and s.toks[s.i].k == "rp" then s.i = s.i + 1 end
    return inner
  end
  if t.k == "fn" then
    s.i = s.i + 1
    local inner
    if s.toks[s.i] and s.toks[s.i].k == "lp" then
      s.i = s.i + 1
      inner = parse_expr(s)
      if s.toks[s.i] and s.toks[s.i].k == "rp" then s.i = s.i + 1 end
    else
      inner = parse_power(s)
    end
    return { n = "fn", fn = t.fn, a = inner }
  end
  s.i = s.i + 1
  return parse_primary(s)
end

-- 分数线 a/b：分子、分母各是一个「项」。
local function split_frac(tokens)
  local toks = tokens
  while true do
    local at
    for i, t in ipairs(toks) do
      if t.k == "frac" then at = i break end
    end
    if not at then return toks end
    local left_from, depth = at - 1, 0
    while left_from >= 1 do
      local t = toks[left_from]
      if t.k == "rp" then depth = depth + 1
      elseif t.k == "lp" then
        if depth == 0 then break end
        depth = depth - 1
      elseif depth == 0 and t.k == "op" then break
      elseif depth == 0 and t.k == "neg" then break
      end
      left_from = left_from - 1
    end
    left_from = left_from + 1
    local right_to, d2 = at + 1, 0
    while right_to <= #toks do
      local t = toks[right_to]
      if t.k == "lp" then d2 = d2 + 1
      elseif t.k == "rp" then
        if d2 == 0 then break end
        d2 = d2 - 1
      elseif d2 == 0 and ((t.k == "op" and (t.c == "+" or t.c == "-")) or t.k == "frac") then
        break
      end
      right_to = right_to + 1
    end
    right_to = right_to - 1
    local left, right = {}, {}
    for i = left_from, at - 1 do left[#left + 1] = toks[i] end
    for i = at + 1, right_to do right[#right + 1] = toks[i] end
    local out = {}
    for i = 1, left_from - 1 do out[#out + 1] = toks[i] end
    if #left == 0 or #right == 0 then
      out[#out + 1] = M.op("/")
    else
      out[#out + 1] = { k = "fracnode", a = left, b = right }
    end
    for i = right_to + 1, #toks do out[#out + 1] = toks[i] end
    toks = out
  end
end

function P.parse_tokens(tokens)
  local toks = split_frac(tokens or {})
  if #toks == 0 then return nil end
  local s = { toks = toks, i = 1 }
  return parse_expr(s)
end

-- ── 求值 ──────────────────────────────────────────────────────
local ev

local function sub_eval(toks, env)
  local s = { toks = toks, i = 1 }
  return ev(parse_expr(s), env)
end

ev = function(node, env)
  if not node then return Math.nan() end
  local t = node.n
  if t == "num" then return node.v end
  if t == "ans" then
    -- 插入时已经记下了那个答案的值：不能临时去读 env.ans，
    -- 否则后面的结果一变，算式里的数字就和值对不上了
    return node.v or env.ans or Math.int(0)
  end
  if t == "neg" then return Math.neg(ev(node.a, env)) end
  if t == "sq" then
    local a = ev(node.a, env)
    return Math.mul(a, a)
  end
  if t == "fact" then return Math.fact(ev(node.a, env)) end
  if t == "fracnode" then
    return Math.div(sub_eval(node.a, env), sub_eval(node.b, env))
  end
  if t == "bin" then
    local a = ev(node.a, env)
    local b = ev(node.b, env)
    if node.c == "/" then
      local q = Math.div_quad(a, b)
      if q then return q end
    end
    if node.c == "+" then return Math.add(a, b) end
    if node.c == "-" then return Math.sub(a, b) end
    if node.c == "*" then return Math.mul(a, b) end
    if node.c == "/" then return Math.div(a, b) end
    if node.c == "^" then return Math.pow(a, b) end
    return Math.nan()
  end
  if t == "fn" then
    local a = ev(node.a, env)
    local f = node.fn
    if f == "sqrt" then return Math.sqrt(a) end
    if f == "cbrt" then return Math.cbrt(a) end
    if f == "sin" then return Math.sin(a, env.deg) end
    if f == "cos" then return Math.cos(a, env.deg) end
    if f == "tan" then return Math.tan(a, env.deg) end
    if f == "asin" then return Math.asin(a, env.deg) end
    if f == "acos" then return Math.acos(a, env.deg) end
    if f == "atan" then return Math.atan(a, env.deg) end
    if f == "ln" then return Math.ln(a) end
    if f == "lg" then return Math.lg(a) end
    return Math.nan()
  end
  return Math.nan()
end

-- env = { ans = 上一次的结果, deg = 是否角度制 }
function M.eval(tokens, env)
  local node = P.parse_tokens(tokens)
  if not node then return nil end
  return ev(node, env or {})
end

-- 算式 → 一行文本（存进 ctx.state）
local OP_TEXT = { ["+"] = "+", ["-"] = "−", ["*"] = "×", ["/"] = "÷", ["^"] = "^", ["!"] = "!", ["sq"] = "²" }
local FN_TEXT2 = {
  sqrt = "√", cbrt = "∛", sin = "sin", cos = "cos", tan = "tan",
  asin = "sin⁻¹", acos = "cos⁻¹", atan = "tan⁻¹", ln = "ln", lg = "lg",
}

function M.text(tokens)
  local out, depth = {}, 0
  for _, t in ipairs(tokens or {}) do
    if t.k == "num" then
      out[#out + 1] = t.text
    elseif t.k == "op" then
      out[#out + 1] = OP_TEXT[t.c] or t.c
    elseif t.k == "fn" then
      out[#out + 1] = FN_TEXT2[t.fn] or t.fn
    elseif t.k == "lp" then
      out[#out + 1] = "("
      depth = depth + 1
    elseif t.k == "rp" then
      if depth > 0 then
        out[#out + 1] = ")"
        depth = depth - 1
      end
    elseif t.k == "frac" then
      out[#out + 1] = "⁄"
    elseif t.k == "ans" then
      out[#out + 1] = "ANS"
    elseif t.k == "neg" then
      out[#out + 1] = "−"
    end
  end
  for _ = 1, depth do out[#out + 1] = ")" end
  return table.concat(out)
end

return M

