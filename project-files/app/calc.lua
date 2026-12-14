-- 科学计算器主界面：竖屏普通键盘、横屏科学键盘，结果按教科书排版显示。
local Math = require("app.math")
local Parser = require("app.parser")
local Rend = require("app.render")
local Fmt = require("app.format")
local Layout = require("app.keypad_layout")
local Config = require("app.config")

local S = Config.S
local M = {}

-- 用键盘上一定有的英文字母表示特殊符号：不同机型的系统字体未必带 ⌫、−、×、÷。
local SAFE = {
  ["⌫"] = "DEL",
  ["−"] = "-",
  ["×"] = "*",
  ["÷"] = "/",
}

local F = nil            -- 字体表
local geo = nil          -- 本帧几何
local key_rects = {}     -- 本帧按键矩形
local cur_keys = {}      -- 本帧按键定义
local pressed_rect = nil -- 按下时的按键矩形（换向后仍能画对反白）
local pressed_landscape = nil

local st = {
  tokens = {},
  ans = nil,
  result = nil,
  shown = "none",        -- none | exact | decimal
  deg = true,
  prefer_exact = true,
  sig = 10,
  error = false,
  inv_mode = false,
  start_orient = "portrait", -- 打开时的方向：portrait | landscape
  ui_scale = "std",      -- 已取消（字号固定为标准档），仅保留字段兼容旧存档
  fixed_dp = 0,          -- 固定小数位数：0 = 不固定
  keep_input = true,     -- 是否保留上次的算式
  key_hints = true,      -- 横屏键盘是否显示中文名称
  grouping = false,      -- 结果千分位分隔
  set_page = 1,          -- 设置页：1 常用 | 2 更多
  as_decimal = false,    -- 结果一律显示小数
  radical_exact = true,  -- 开不尽的根号保留最简形式；关掉就出小数
  radical_hint = nil,    -- 刚算出的最简根号（供「√小数」按钮切换）
  percent = false,       -- 结果以百分号显示（竖屏 % 键）
  screen = "calc",       -- calc | settings
  sel = 1,               -- 按键焦点（无触摸机型）
  pressed = nil,         -- 按下反馈的键 id
  press_timer = nil,
}

-- ── 状态读写 ──────────────────────────────────────────────────
local function exact_state(v)
  if v == nil or v.r == nil then return nil end
  return { n = v.n, d = v.d, r = v.r, k = v.k or 0 }
end

local function load_exact(t)
  if type(t) ~= "table" then return nil end
  if t.num ~= nil then return Math.num(t.num + 0.0) end
  local n, d = t.n, t.d
  if type(n) ~= "number" or type(d) ~= "number" or d == 0 then return nil end
  -- r 缺省当作 1（没有根号）；k 缺省当作 0
  local r = type(t.r) == "number" and t.r or 1
  local k = type(t.k) == "number" and t.k or 0
  local v = Math.make(n, d, r, k)
  if not Math.valid(v) then return nil end
  return v
end

local function save_state(ctx)
  if not ctx.state then return end
  local s = ctx.state
  s.tokens = Fmt.tokens_text(st.tokens)
  s.deg = st.deg
  s.prefer_exact = st.prefer_exact
  s.sig = st.sig
  s.screen = st.screen
  s.ans = exact_state(st.ans) or (st.ans and { num = st.ans.v } or nil)
  s.result = exact_state(st.result) or (st.result and { num = st.result.v } or nil)
  s.shown = st.shown
  s.start_orient = st.start_orient
  s.key_hints = st.key_hints
  s.fixed_dp = st.fixed_dp
  s.grouping = st.grouping
  s.as_decimal = st.as_decimal
  s.radical_exact = st.radical_exact
  s.percent = st.percent
  -- 算式里每处「上次答案」当时显示的文字和值，按顺序存；还原时贴回去
  local ats = {}
  for _, t in ipairs(st.tokens or {}) do
    if t.k == "ans" then
      ats[#ats + 1] = {
        d = t.disp,
        e = t.v and (exact_state(t.v) or { num = t.v.v }) or nil,
      }
    end
  end
  s.ans_tokens = (#ats > 0) and ats or nil
end

local function restore(ctx)
  local s = ctx.state or {}
  st.deg = s.deg ~= false
  st.prefer_exact = s.prefer_exact ~= false
  st.sig = s.sig or 10
  st.start_orient = (s.start_orient == "landscape") and "landscape" or "portrait"
  st.key_hints = s.key_hints ~= false
  st.fixed_dp = s.fixed_dp or 0
  st.keep_input = s.keep_input ~= false
  st.grouping = s.grouping == true
  st.as_decimal = s.as_decimal == true
  st.radical_exact = s.radical_exact ~= false
  st.percent = s.percent == true
  st.screen = "calc"
  if s.ans then
    st.ans = s.ans.num and Math.num(s.ans.num) or load_exact(s.ans)
  end
  if s.result then
    st.result = s.result.num and Math.num(s.result.num) or load_exact(s.result)
    st.shown = s.shown == "exact" and "exact" or (st.result and "decimal" or "none")
  end
  st.tokens = Fmt.text_tokens(s.tokens)
  -- 存档里写的是 ANS，还原后把当时显示的文字和值贴回去，算式里看到的仍是那个数字
  local saved = type(s.ans_tokens) == "table" and s.ans_tokens or {}
  local k = 0
  for _, t in ipairs(st.tokens) do
    if t.k == "ans" then
      k = k + 1
      local rec = saved[k]
      if type(rec) == "table" then
        t.disp = type(rec.d) == "string" and rec.d or nil
        if type(rec.e) == "table" then
          t.v = rec.e.num and Math.num(rec.e.num) or load_exact(rec.e)
        end
      end
      t.v = t.v or st.ans
    end
  end
  if not st.keep_input then
    st.tokens = {}
    st.result = nil
    st.shown = "none"
  end
end

-- 字号表：只打开用到的那几档
local FONT_CACHE = {}
local function drop_result()
  st.result = nil
  st.shown = "none"
  st.error = false
end

-- 清空算式：必须定义在 add_number 之前，否则 add_number 里拿到的是 nil
local function clear_all()
  st.tokens = {}
  st.result = nil
  st.shown = "none"
  st.error = false
  st.percent = false
end

-- 算式里要引用上次答案时，插入的不是「ANS」字样，而是那个答案本身的数字：
-- 结果当前显示成什么（精确的 1/3、2√2 或小数），算式里就写什么。
local function ans_token()
  local t = Parser.ans()
  if st.ans and Math.valid(st.ans) then
    t.v = st.ans
    -- 显示的写法与参与计算的值必须一致：有精确形式就写精确形式（1/3、2√2），
    -- 否则写小数；不能写小数却用分数去算，否则算式里的数字对不上结果。
    local txt
    if Fmt.has_exact(st.ans) then
      txt = Fmt.value_text(st.ans, st.sig)
    else
      txt = Fmt.decimal_text(st.ans, st.sig, nil, st.fixed_dp > 0 and st.fixed_dp or nil)
    end
    if txt and txt ~= "" and txt ~= "错误" then
      -- 负数或带 / √ 的精确值加括号：避免 -5^2 歧义，也让 (1/3)÷3 看得清楚
      if txt:sub(1, 1) == "-" or txt:find("[/√∛]") then txt = "(" .. txt .. ")" end
      t.disp = txt
    end
  end
  return t
end

local function add_number(ch)
  -- 有结果时按数字：开始新算式（ANS 只在按 ANS 时才用）
  if st.result then clear_all() end
  if st.error then clear_all() end
  local last = st.tokens[#st.tokens]
  -- 刚按了 ")" 之后直接接数字：补一个乘号，避免 2(3)4 这种歧义
  if last and last.k == "rp" and ch:match("^[0-9]$") then
    st.tokens[#st.tokens + 1] = Parser.op("*")
  end
  -- 小数点：当前数字里已经有小数点就不再接受
  if ch == "." then
    local cur = st.tokens[#st.tokens]
    if cur and cur.k == "num" and cur.text:find("%.") then return false end
    if not cur or cur.k ~= "num" then
      Parser.push_number(st.tokens, "0")
    end
  end
  return Parser.push_number(st.tokens, ch)
end

local function add_op(c)
  if st.error then
    st.tokens = {}
    st.error = false
  end
  if st.result then
    st.tokens = { ans_token() }
    st.result = nil
    st.shown = "none"
  end
  local last = st.tokens[#st.tokens]
  if last and last.k == "op" then
    -- 连续按运算符：只替换，不堆成 1+×2
    last.c = c
  elseif last and last.k == "neg" then
    return
  elseif #st.tokens == 0 then
    -- 空算式：只有负号有意义
    if c == "-" then st.tokens[1] = Parser.neg() end
  else
    st.tokens[#st.tokens + 1] = Parser.op(c)
  end
  Parser.finalize_numbers(st.tokens)
end

local function add_fn(name)
  if st.result then
    st.tokens = {}
    st.result = nil
    st.shown = "none"
  end
  if st.error then st.tokens = {} st.error = false end
  Parser.finalize_numbers(st.tokens)
  st.tokens[#st.tokens + 1] = Parser.fn(name)
  st.tokens[#st.tokens + 1] = Parser.lp()
end

local function append_token(tok)
  if st.result then
    st.tokens = {}
    drop_result()
  end
  Parser.finalize_numbers(st.tokens)
  st.tokens[#st.tokens + 1] = tok
end

local function backspace()
  if st.result then
    st.result = nil
    st.shown = "none"
    return
  end
  local last = st.tokens[#st.tokens]
  if not last then return end
  if last.k == "num" and #last.text > 1 then
    last.text = last.text:sub(1, -2)
    last.v = Math.from_text(last.text)
  else
    st.tokens[#st.tokens] = nil
  end
  st.error = false
end

local function toggle_sign()
  if st.result then
    local v = st.result
    local nv = Math.neg(v)
    st.tokens = {}
    drop_result()
    local txt = Fmt.value_text(nv, st.sig)
    -- 带 / √ 的写法加括号，避免看起来像个正数
    if txt:find("[/√∛]") or txt:sub(1, 1) == "-" then txt = "(" .. txt .. ")" end
    append_token(Parser.num(txt, nv))
    return
  end
  if #st.tokens == 0 then
    add_op("-")
    return
  end
  local start = #st.tokens
  while start > 1 do
    local tk = st.tokens[start - 1]
    if tk.k == "op" or tk.k == "lp" then break end
    start = start - 1
  end
  local seg = {}
  for i = start, #st.tokens do seg[#seg + 1] = st.tokens[i] end
  if #seg == 0 then return end
  if seg[1].k == "neg" then
    table.remove(seg, 1)
  else
    table.insert(seg, 1, Parser.neg())
  end
  local out = {}
  for i = 1, start - 1 do out[#out + 1] = st.tokens[i] end
  out[#out + 1] = Parser.lp()
  for _, tk in ipairs(seg) do out[#out + 1] = tk end
  out[#out + 1] = Parser.rp()
  st.tokens = out
  drop_result()
end

-- 百分号：把最后一项当成百分数。课本计算器习惯：
--   1/3 %  → 0.0033…（带 % 显示）
--   50 × 20 %  → 10
--   200 + 10 %  → 220（加减时 % 相对左操作数）
local function percent_key()
  if st.result then
    -- 结果上按 %：在「原值」与「百分数」之间切换（1/3 → 33.33…%，再按一次回到 0.3333…）
    local target = st.percent and Math.div(st.result, Math.int(100)) or Math.mul(st.result, Math.int(100))
    if Math.valid(target) then
      st.result = target
      st.ans = target
      st.shown = "decimal"
      st.percent = not st.percent
    end
    return
  end
  if #st.tokens == 0 then return end
  local last = st.tokens[#st.tokens]
  if not last or last.k ~= "num" then return end
  -- 把最后一项（数字或括号组）变成「它 / 100」
  local startIdx = #st.tokens
  local depth = 0
  while startIdx > 1 do
    local tk = st.tokens[startIdx - 1]
    if tk.k == "rp" then depth = depth + 1
    elseif tk.k == "lp" then
      if depth == 0 then break end
      depth = depth - 1
    elseif depth == 0 and tk.k == "op" then break
    end
    startIdx = startIdx - 1
  end
  local head = {}
  for i = 1, startIdx - 1 do head[#head + 1] = st.tokens[i] end
  head[#head + 1] = Parser.lp()
  for i = startIdx, #st.tokens do head[#head + 1] = st.tokens[i] end
  head[#head + 1] = Parser.rp()
  head[#head + 1] = Parser.op("/")
  head[#head + 1] = Parser.num("100", Math.int(100))
  st.tokens = head
  Parser.finalize_numbers(st.tokens)
end

-- 1/x：对当前这一项取倒数。有结果时对结果取。
-- 1/x：对当前这一项取倒数并直接算出结果（不再只摆成 1÷(8) 等用户再按等号）
local press_equals

local function reciprocal()
  if st.result then
    -- 对当前显示的结果本身取倒数，不再重新求值原算式
    local r = Math.div(Math.int(1), st.result)
    if Math.valid(r) then
      st.result = r
      st.ans = r
      st.percent = false
      st.radical_hint = nil
      st.tokens = {}
      st.shown = "decimal"
      if st.prefer_exact and not st.as_decimal and Fmt.has_exact(r) then st.shown = "exact" end
    end
    return
  end
  if #st.tokens == 0 then
    -- 空算式：有 ANS 就取 1/ANS，否则先摆好 1÷(，等用户接着输入
    if st.ans then
      local r = Math.div(Math.int(1), st.ans)
      if Math.valid(r) then
        st.result = r
        st.ans = r
        st.percent = false
        st.shown = (st.prefer_exact and not st.as_decimal and Fmt.has_exact(r)) and "exact" or "decimal"
      end
    else
      st.tokens = { Parser.num("1", Math.int(1)), Parser.op("/"), Parser.lp() }
    end
    return
  end
  local last = st.tokens[#st.tokens]
  if not last or (last.k ~= "num" and last.k ~= "rp") then return end
  -- 找最后一项的起点（数字或括号组）
  local startIdx = #st.tokens
  local depth = 0
  while startIdx > 1 do
    local tk = st.tokens[startIdx - 1]
    if tk.k == "rp" then depth = depth + 1
    elseif tk.k == "lp" then
      if depth == 0 then break end
      depth = depth - 1
    elseif depth == 0 and tk.k == "op" then break
    end
    startIdx = startIdx - 1
  end
  local out = {}
  for i = 1, startIdx - 1 do out[#out + 1] = st.tokens[i] end
  out[#out + 1] = Parser.num("1", Math.int(1))
  out[#out + 1] = Parser.op("/")
  out[#out + 1] = Parser.lp()
  for i = startIdx, #st.tokens do out[#out + 1] = st.tokens[i] end
  out[#out + 1] = Parser.rp()
  st.tokens = out
  drop_result()
  Parser.finalize_numbers(st.tokens)
  -- 立即求值：按 1/x 就应该看到 1/8 这样的分数，而不是一个待算的式子
  press_equals()
end

local function close_sum()
  -- 输入区里的括号补齐（求值时 parser 会自动补，这里只为显示）
  local depth = 0
  for _, tk in ipairs(st.tokens) do
    if tk.k == "lp" then depth = depth + 1
    elseif tk.k == "rp" then depth = math.max(0, depth - 1) end
  end
  for _ = 1, depth do st.tokens[#st.tokens + 1] = Parser.rp() end
end
M.close_sum = close_sum

-- 最简根号 ↔ 小数：只对含开不尽根号的结果有效
local function toggle_radical()
  local v = st.result
  if st.result and st.shown ~= "none" and Fmt.is_radical(st.result) then
    st.shown = st.shown == "exact" and "decimal" or "exact"
    return
  end
  if v and Math.valid(v) and Fmt.has_exact(v) then
    st.shown = st.shown == "exact" and "decimal" or "exact"
  end
end

press_equals = function()
  if #st.tokens == 0 then
    if st.ans then
      st.tokens = { ans_token() }
      drop_result()
    end
    return
  end
  if st.result and st.shown ~= "none" then
    -- 多按等号：精确 ↔ 小数
    if Fmt.has_exact(st.result) then
      st.shown = st.shown == "exact" and "decimal" or "exact"
    else
      st.shown = "decimal"
    end
    return
  end
  close_sum()
  local value = Parser.eval(st.tokens, { ans = st.ans or Math.int(0), deg = st.deg })
  if not value or not Math.valid(value) then
    st.error = true
    st.result = nil
    st.shown = "none"
    return
  end
  st.result = value
  st.ans = value
  st.percent = false
  st.radical_hint = nil
  if st.as_decimal or not st.prefer_exact or not Fmt.has_exact(value) then
    st.shown = "decimal"
  elseif not st.radical_exact and Fmt.is_radical(value) then
    -- 设置里选了「开不尽的根号显示小数」
    st.shown = "decimal"
    st.radical_hint = value
  else
    st.shown = "exact"
  end
end

-- ── 按键 ──────────────────────────────────────────────────────
local function toggle_orientation(ctx)
  if not ctx.screen.set_orientation then return end
  local want = ctx.screen.orientation == "landscape" and "portrait" or "landscape"
  ctx.screen:set_orientation(want)
end

local KEY_FN = { sin = "sin", cos = "cos", tan = "tan", asin = "asin", acos = "acos", atan = "atan", ln = "ln", log = "lg", sqrt = "sqrt", cbrt = "cbrt" }

local function do_key(ctx, id)
  if id:match("^%d$") then
    add_number(id)
  elseif id == "dot" then
    add_number(".")
  elseif id == "add" then add_op("+")
  elseif id == "sub" then add_op("-")
  elseif id == "mul" then add_op("*")
  elseif id == "div" then add_op("/")
  elseif id == "pow" then add_op("^")
  elseif id == "eq" then press_equals()
  elseif id == "clear" then clear_all()
  elseif id == "back" then backspace()
  elseif id == "sign" then
    -- 竖屏：开不尽的根号在「最简形式」与「小数」之间切换
    if not geo.landscape then
      toggle_radical()
    else
      toggle_sign()
    end
  elseif id == "pct" then
    percent_key()
  elseif id == "recip" then
    -- 倒数：把当前算式（或最近一个数）变成 1/(它)
    reciprocal()
  elseif id == "sq" then append_token(Parser.op("sq"))
  elseif id == "fact" then append_token(Parser.op("!"))
  elseif id == "pi" then append_token(Parser.num("π", Math.ex(1, 1, 1, 1)))
  elseif id == "e" then append_token(Parser.num("e", Math.num(math.exp(1))))
  elseif id == "ans" then
    -- 没有上次答案时不插入任何东西，避免算式里凭空出现一个 ANS
    if st.ans then append_token(ans_token()) end
  elseif id == "lp" then append_token(Parser.lp())
  elseif id == "rp" then append_token(Parser.rp())
  elseif id == "frac" then append_token(Parser.frac())
  elseif id == "toggle_unit" then st.deg = not st.deg
  elseif id == "settings" then
    st.screen = "settings"
    return "full"
  elseif id == "award" then
    -- 「转小数 / 转精确」：结果在两种形式间切换
    if st.result then
      if Fmt.has_exact(st.result) then
        st.shown = st.shown == "exact" and "decimal" or "exact"
      else
        st.shown = "decimal"
      end
    end
  elseif KEY_FN[id] then
    add_fn(KEY_FN[id])
  end
  save_state(ctx)
  return nil
end

-- ── 布局 ──────────────────────────────────────────────────────
local function build(ctx, W, H)
  local landscape = W > H
  key_rects = {}
  local g = { landscape = landscape, W = W, H = H }
  geo = g
  if st.screen == "settings" then return end

  local def = landscape and Layout.science(st.deg, function(k) return ctx.i18n:t(k) end)
    or Layout.portrait()
  cur_keys = def.keys
  local ncol = #def.cols
  local rows = 0
  do
    -- 按 span 累加行数，与下面摆位用同一套算法
    local col = 0
    for _, k in ipairs(def.keys) do
      local span = k.span or 1
      if col + span > ncol then col = 0; rows = rows + 1 end
      col = col + span
      if col >= ncol then col = 0; rows = rows + 1 end
    end
    if col > 0 then rows = rows + 1 end
  end
  local mark_h = F.tiny.line_height + S.xs      -- 水印那一行，谁都不能压

  if landscape then
    -- 横屏：上面是算式与结果（占满屏宽），下面是键盘，水印贴最底
    local gap = S.xs
    local top_h = math.min(math.max(H * 42 // 100, 160), 210)
    local ky = top_h + S.xs
    local kw = (W - 2 * S.sm - gap * (ncol - 1)) // ncol
    local kh = (H - ky - mark_h - gap * (rows - 1)) // rows
    local col, row = 0, 0
    for i, k in ipairs(def.keys) do
      local span = k.span or 1
      if col + span > ncol then col, row = 0, row + 1 end
      local w = kw * span + gap * (span - 1)
      key_rects[i] = { id = k.id, style = k.style, label = k.label, hint = k.hint,
        x = S.sm + col * (kw + gap), y = ky + row * (kh + gap), w = w, h = kh }
      col = col + span
      if col >= ncol then col, row = 0, row + 1 end
    end
    g.disp = { x = S.sm, y = S.xs, w = W - 2 * S.sm, h = top_h - S.xs }
  else
    -- 竖屏：上面结果区，下面 4 列数字键盘
    local gap = S.sm
    local disp_h = math.min(H * 34 // 100, 280)
    local ky = disp_h + S.sm
    local kw = (W - 2 * S.md - gap * (ncol - 1)) // ncol
    local kh = (H - ky - mark_h - gap * (rows - 1)) // rows
    local col, row = 0, 0
    for i, k in ipairs(def.keys) do
      local span = k.span or 1
      if col + span > ncol then col, row = 0, row + 1 end
      local w = kw * span + gap * (span - 1)
      key_rects[i] = { id = k.id, style = k.style, label = k.label, hint = k.hint,
        x = S.md + col * (kw + gap), y = ky + row * (kh + gap), w = w, h = kh }
      col = col + span
      if col >= ncol then col, row = 0, row + 1 end
    end
    g.disp = { x = S.md, y = S.sm, w = W - 2 * S.md, h = disp_h - S.sm }
  end
  g.rot, g.full = nil, nil
end

-- ── 绘制 ──────────────────────────────────────────────────────
-- 按下反馈：先画出反白，下一帧之后再把结果推上去（上屏期间的重画会合并成一帧）。
local function press_feedback(ctx, id, rect, landscape)
  st.pressed = id
  pressed_rect = rect
  pressed_landscape = landscape
  if st.press_timer then st.press_timer:cancel() end
  st.press_timer = ctx:after(160, function()
    st.pressed = nil
    pressed_rect = nil
    st.press_timer = nil
    ctx:invalidate()
  end)
end

-- 按键副标签：走词条，没有就退成空
local CUR_CTX = nil
local function sub_text(key)
  if not CUR_CTX or type(key) ~= "string" or key == "" then return nil end
  local s = CUR_CTX.i18n:t(key)
  if type(s) ~= "string" or s == key then return nil end
  return s
end

local function draw_key(ctx, g, r)
  local label = r.label
  local pressed = st.pressed == r.id
  -- 等于键和运算符键：黑底白字；数字键：白底黑字。按下时反白
  local solid = r.style == "eq" or r.style == "op"
  if pressed then solid = not solid end
  local fg = solid and 0 or 15
  if solid then
    g:rect(r.x, r.y, r.w, r.h, { fill = true, radius = S.radius })
  else
    g:rect(r.x, r.y, r.w, r.h, { radius = S.radius, line_width = 2 })
  end

  local cx, cy = r.x + r.w // 2, r.y + r.h // 2
  local pad = S.sm
  local maxw = r.w - 2 * pad

  -- 说明文字：短就画在键名下方，长就整行省掉，绝不挤占键名
  -- 设置里关了「按键中文名称」就不画（只影响横屏键盘，竖屏保持原样）
  -- 中文名称只出现在横屏键盘，并受设置里的开关控制；竖屏保持纯符号大字键
  local show_sub = (geo and geo.landscape) and st.key_hints
  local sub = show_sub and sub_text(r.hint) or nil
  local sub_font = F.tiny
  if sub and sub_font:measure(sub) > maxw then sub = nil end

  -- 键名字号：按宽度和高度一起挑，数字/符号用最大的那档
  local cands = { F.key_big, F.key, F.key_small, F.key_tiny }
  local main
  for _, f in ipairs(cands) do
    local need = sub and (f.line_height + sub_font.line_height + 2) or f.line_height
    if f:measure(label) <= maxw and need <= r.h - 2 * S.xs then
      main = f
      break
    end
  end
  main = main or F.key_tiny

  if sub then
    local gap = 2
    local total = main.line_height + sub_font.line_height + gap
    local y0 = cy - total // 2
    g:text(cx, y0 + main.line_height // 2, label,
      { font = main, align = "center", valign = "middle", color = fg })
    g:text(cx, y0 + main.line_height + gap + sub_font.line_height // 2, sub,
      { font = sub_font, align = "center", valign = "middle", color = fg })
  else
    g:text(cx, cy, label, { font = main, align = "center", valign = "middle", color = fg })
  end
end
local function fit_font(text, start_px, min_px, max_w)
  local _ = min_px
  return F.__fit(text, max_w, start_px)
end

local function draw_result(ctx, g, box)
  local left, right = box.x, box.x + box.w
  local landscape = geo and geo.landscape
  -- 结果区：上面一行是算式，下面大字是结果；两者都在框内，不越界
  -- 横屏高度紧，算式用小一档，把高度留给结果（分数、根号要两层高）
  local tiers_in = landscape and { F.key, F.small, F.tiny } or { F.key_big, F.key, F.num }
  local in_font = tiers_in[1]
  local in_h = in_font.line_height
  local in_y = box.y + in_h // 2 + S.xs
  if #st.tokens == 0 then
    g:text(right, in_y, "0", { font = in_font, valign = "middle", align = "right" })
  else
    local start = Fmt.window(st.tokens, in_font, box.w)
    local w = 0
    for i = start, #st.tokens do w = w + in_font:measure(Fmt.text_of(st.tokens[i], in_font)) end
    for _, f in ipairs(tiers_in) do
      in_font = f
      start = Fmt.window(st.tokens, f, box.w)
      w = 0
      for i = start, #st.tokens do w = w + f:measure(Fmt.text_of(st.tokens[i], f)) end
      if w <= box.w and f.line_height <= box.h // 3 then break end
    end
    in_h = in_font.line_height
    in_y = box.y + in_h // 2 + S.xs
    Fmt.draw_inline(g, st.tokens, start, right - w, in_y, in_font, 15)
  end

  local node
  if st.error then
    node = Rend.row({ Rend.text(ctx.i18n:t("calc.error")) })
  elseif st.result and st.shown ~= "none" then
    node = Fmt.result_node(st.result, st.shown == "exact" and not st.percent, st.sig,
      ctx.i18n:t("calc.error"), st.grouping, st.fixed_dp)
    if st.percent and node then node = Rend.row({ node, Rend.text("%") }) end
  end
  if not node then return end

  local top_limit = in_y + in_h // 2 + S.sm      -- 结果不能压到算式
  local avail_h = box.y + box.h - top_limit
  local tiers = {
    { num = F.giant, small = F.huge },
    { num = F.huge, small = F.big },
    { num = F.big, small = F.title },
    { num = F.title, small = F.body },
    { num = F.body, small = F.small },
    { num = F.small, small = F.tiny },
    { num = F.tiny, small = F.tiny },
  }
  local fonts, w, h = tiers[1], 0, 0
  local fit_w, fit_h = false, false
  for _, set in ipairs(tiers) do
    fonts = set
    w = Rend.width(node, fonts)
    h = Rend.height(node, fonts)
    if w <= box.w then fit_w = true else fit_w = false end
    fit_h = h <= avail_h
    if fit_w and fit_h then break end
  end
  if not fit_w then
    -- 宽度实在放不下：退成一行。精确值退成斜杠写法（1/8），不退成小数
    local plain
    if st.shown == "exact" then
      plain = Fmt.value_text(st.result, st.sig, ctx.i18n:t("calc.error"))
    else
      plain = Fmt.decimal_text(st.result, st.sig, ctx.i18n:t("calc.error"), st.fixed_dp)
      if st.grouping then plain = Math.group_digits(plain) end
    end
    if st.percent then plain = plain .. "%" end
    local font = fit_font(plain, 48, 20, box.w)
    local y = box.y + box.h - font.line_height // 2 - S.xs
    g:text(right, y, plain, { font = font, valign = "middle", align = "right" })
    return
  end
  -- 高度不够时就用最小档画出来（分数、根号不能被挤成小数），位置仍在框内
  local y = box.y + box.h - h // 2 - S.xs
  if y - h // 2 < top_limit then y = top_limit + h // 2 end
  Rend.draw(g, node, right - w, y, fonts, 15)
end

-- 顶栏：左边三角函数单位，中间当前显示形式，右边只有一个切换方向的按钮
-- 顶栏：左边是设置按钮，中间是当前显示形式，右边只有一个切换方向的按钮
local function draw_status(ctx, g, box)
  local sy = box.y + box.h // 2
  local bar_font = F.tiny
  local btn_h = bar_font.line_height + 2 * S.xs

  -- 左上角：设置
  local set_text = ctx.i18n:t("calc.settings")
  local set_w = bar_font:measure(set_text) + 2 * S.md
  local sr = { x = box.x, y = sy - btn_h // 2, w = set_w, h = btn_h }
  g:rect(sr.x, sr.y, sr.w, sr.h, { radius = S.radius, line_width = 1 })
  g:text(sr.x + sr.w // 2, sr.y + sr.h // 2, set_text,
    { font = bar_font, align = "center", valign = "middle" })
  geo.set = sr

  -- 右上角：切换方向（只有一个）
  local arrow = ctx.i18n:t(geo.landscape and "calc.to_portrait" or "calc.to_landscape")
  local bw = bar_font:measure(arrow) + 2 * S.md
  local r = { x = box.x + box.w - bw, y = sr.y, w = bw, h = btn_h }
  g:rect(r.x, r.y, r.w, r.h, { radius = S.radius, line_width = 1 })
  g:text(r.x + r.w // 2, r.y + r.h // 2, arrow, { font = bar_font, align = "center", valign = "middle" })
  geo.rot = r

  -- 中间：当前显示形式（放得下才画）
  local note
  if st.error then note = nil
  elseif st.result and st.shown ~= "none" then
    if st.percent then note = ctx.i18n:t("calc.percent")
    elseif st.shown == "exact" then note = ctx.i18n:t("calc.exact")
    else note = ctx.i18n:t("calc.decimal") end
  elseif st.as_decimal then
    note = ctx.i18n:t("calc.decimal")
  end
  if note then
    local note_x = sr.x + sr.w + S.md
    local room = r.x - S.sm - note_x
    if room > 0 and bar_font:measure(note) <= room then
      g:text(note_x, sy, note, { font = bar_font, valign = "middle" })
    end
  end
end

local function draw_display(ctx, g, box)
  -- 顶栏 + 结果，都挤在 box 里：算式在顶栏下第一行，结果靠底部
  local bar = { x = box.x, y = box.y, w = box.w, h = F.tiny.line_height + 2 * S.xs }
  draw_status(ctx, g, bar)
  local body = { x = box.x, y = bar.y + bar.h + S.xs, w = box.w,
    h = box.y + box.h - (bar.y + bar.h + S.xs) }
  draw_result(ctx, g, body)
end

-- 水印：页面底部一行小字，不挡按钮、不挡结果
local function draw_watermark(ctx, g)
  local mark = ctx.i18n:t("app.watermark")
  local W, H = g:size()
  g:text(W - S.sm, H - S.xs // 2, mark, {
    font = F.tiny, align = "right", valign = "bottom", color = 15,
  })
end

-- 顶栏：左边是三角函数单位，中间是当前显示形式，右边只有一个切换方向的按钮
local function settings_rows()
  local function opt(key, on, v) return { key = key, on = on, v = v } end
  if st.set_page == 2 then
    return {
      { id = "set_sig", key = "settings.precision",
        options = { opt("8", st.sig == 8, 8), opt("10", st.sig == 10, 10), opt("12", st.sig == 12, 12) } },
      { id = "set_dp", key = "settings.decimals",
        options = { opt("settings.dp_auto", st.fixed_dp == 0, 0), opt("2", st.fixed_dp == 2, 2), opt("4", st.fixed_dp == 4, 4), opt("6", st.fixed_dp == 6, 6) } },
      { id = "set_group", key = "settings.grouping",
        options = { opt("settings.on", st.grouping, true), opt("settings.off", not st.grouping, false) } },
      { id = "set_hints", key = "settings.key_hints",
        options = { opt("settings.hints_on", st.key_hints, true), opt("settings.hints_off", not st.key_hints, false) } },
      { id = "set_keep", key = "settings.keep",
        options = { opt("settings.on", st.keep_input, true), opt("settings.off", not st.keep_input, false) } },
      { id = "set_about", key = "settings.about",
        options = { opt("settings.about_open", false, 1) } },
      { id = "set_page", key = "settings.more",
        options = { opt("settings.page_common", false, 1), opt("settings.page_more", true, 2) } },
    }
  end
  return {
    { id = "set_start", key = "settings.start",
      options = { opt("settings.start_portrait", st.start_orient == "portrait", "portrait"),
                  opt("settings.start_landscape", st.start_orient == "landscape", "landscape") } },
    { id = "set_display", key = "settings.display",
      options = { opt("settings.exact_first", st.prefer_exact, true), opt("settings.decimal_first", not st.prefer_exact, false) } },
    { id = "set_format", key = "settings.format",
      options = { opt("settings.frac", not st.as_decimal, false), opt("settings.decimal", st.as_decimal, true) } },
    { id = "set_radical", key = "settings.radical",
      options = { opt("settings.radical_exact", st.radical_exact, true), opt("settings.radical_decimal", not st.radical_exact, false) } },
    { id = "set_unit", key = "settings.unit",
      options = { opt("settings.deg", st.deg, true), opt("settings.rad", not st.deg, false) } },
    { id = "set_page", key = "settings.more",
      options = { opt("settings.page_common", true, 1), opt("settings.page_more", false, 2) } },
  }
end

-- 一个选项按钮：选中反白，字号按宽度自动降，绝不出框
local function draw_option(ctx, g, br, o, f1, f2, f3)
  local text = ctx.i18n:t(o.key)
  local f = f1
  local limit = br.w - 2 * S.sm
  if f:measure(text) > limit then f = f2 end
  if f:measure(text) > limit then f = f3 end
  if o.on then
    g:rect(br.x, br.y, br.w, br.h, { fill = true, radius = S.radius })
    g:text(br.x + br.w // 2, br.y + br.h // 2, text,
      { font = f, align = "center", valign = "middle", color = 0 })
  else
    g:rect(br.x, br.y, br.w, br.h, { radius = S.radius, line_width = 1 })
    g:text(br.x + br.w // 2, br.y + br.h // 2, text,
      { font = f, align = "center", valign = "middle" })
  end
end

local function draw_settings(ctx, g, W, H)
  local landscape = W > H
  local rows = settings_rows()
  local gap = S.sm
  local mark_h = F.tiny.line_height

  -- 横屏：标题、行、返回按钮分三块，行左标题右按钮；竖屏：标题在上，行内标题上、按钮下
  local title_h = F.title.line_height
  local x = landscape and S.margin or S.lg
  local top = S.sm
  g:text(x, top + title_h // 2, ctx.i18n:t("settings.title"),
    { font = F.title, valign = "middle" })

  local back_h = math.max(S.control, F.body.line_height + 2 * S.sm)
  local back = nil
  local list_top = top + title_h + (landscape and S.sm or S.lg)

  if landscape then
    -- 横屏把「完成」放在右上角，腾出整块高度给设置行
    local label = ctx.i18n:t("settings.back")
    local bw = F.body:measure(label) + 3 * S.md
    back = { x = W - S.margin - bw, y = top, w = bw, h = back_h }
    geo.back = back
    g:rect(back.x, back.y, back.w, back.h, { fill = true, radius = S.radius })
    g:text(back.x + back.w // 2, back.y + back.h // 2, label,
      { font = F.body, align = "center", valign = "middle", color = 0 })
  else
    back = { x = x, y = H - S.margin - mark_h - S.sm - back_h, w = W - 2 * x, h = back_h }
    geo.back = back
  end

  -- 可用高度：竖屏算到「完成」按钮上方，横屏算到屏幕底部（完成在右上角）
  local bottom = landscape and (H - S.sm - mark_h) or (back.y - S.sm - mark_h)
  local avail = bottom - list_top
  local n = #rows

  -- 横屏一行只摆一项，标题与按钮同一行；竖屏保持标题在上
  local row_h = math.min(math.max((avail - gap * (n - 1)) // n, 44), landscape and 64 or 92)

  geo.rows = {}
  for i, row in ipairs(rows) do
    local r = { x = x, y = list_top + (i - 1) * (row_h + gap), w = W - 2 * x, h = row_h }
    local label = ctx.i18n:t(row.key)
    local m = #row.options
    geo.rows[i] = { r = r, row = row }

    if landscape then
      -- 左标题、右按钮，全部同一行垂直居中
      local title_w = F.body:measure(label)
      g:text(r.x, r.y + r.h // 2, label, { font = F.body, valign = "middle" })
      local btn_h = math.max(r.h - 2 * S.xs, 36)
      local room = r.w - title_w - S.lg
      local bw = math.min(160, math.max(room // m, 64))
      local bx0 = r.x + r.w - m * bw - (m - 1) * gap
      for j = 1, m do
        local o = row.options[j]
        local br = { x = bx0 + (j - 1) * (bw + gap), y = r.y + (r.h - btn_h) // 2, w = bw, h = btn_h }
        draw_option(ctx, g, br, o, F.key_small, F.key_tiny, F.tiny)
        geo.rows[i][j] = br
      end
    else
      local th = F.body.line_height
      local btn_h = math.max(r.h - th - S.xs, 40)
      g:text(r.x, r.y + th // 2, label, { font = F.body, valign = "middle" })
      local bw = (r.w - gap * (m - 1)) // m
      for j = 1, m do
        local o = row.options[j]
        local br = { x = r.x + (j - 1) * (bw + gap), y = r.y + th + S.xs, w = bw, h = btn_h }
        draw_option(ctx, g, br, o, F.key_small, F.key_tiny, F.tiny)
        geo.rows[i][j] = br
      end
    end
  end

  if not landscape then
    g:rect(back.x, back.y, back.w, back.h, { fill = true, radius = S.radius })
    g:text(back.x + back.w // 2, back.y + back.h // 2, ctx.i18n:t("settings.back"),
      { font = F.body, align = "center", valign = "middle", color = 0 })
  end
end

-- 字体缺手写符号（÷ × ²）时退回 ASCII，避免算式里缺字
local function adapt_symbols()
  if not F then return end
  -- 任一要用到的字号缺这个字形（量出宽度为 0）就整体换 ASCII，保证每处一致
  local function has(sym)
    for _, name in ipairs({ "tiny", "small", "body", "num", "key_small", "key", "key_big", "title", "big", "huge", "giant" }) do
      local f = F[name]
      if f and f.measure and f:measure(sym) == 0 then return false end
    end
    return true
  end
  Fmt.SYM.div = has("÷") and "÷" or "/"
  Fmt.SYM.mul = has("×") and "×" or "*"
  Fmt.SYM.sq = has("²") and "²" or "^2"
end
M.adapt_symbols = adapt_symbols

function M.load(ctx)
  restore(ctx)
  F = Config.open(ctx)
  adapt_symbols()
  -- 打开时方向：设置里选了固定方向就转过去，auto 则跟随设备
  if ctx.screen and ctx.screen.set_orientation
    and ctx.screen.orientation ~= st.start_orient then
    ctx.screen:set_orientation(st.start_orient)
  end
end

local first_draw = true

-- 按宽度折行（中文一字一字量），用于说明文字
local function wrap_lines(text, font, maxw)
  local lines, cur = {}, ""
  for _, cp in utf8.codes(text) do
    local ch = utf8.char(cp)
    if ch == "\n" then
      lines[#lines + 1] = cur
      cur = ""
    else
      local trial = cur .. ch
      if font:measure(trial) > maxw and #cur > 0 then
        lines[#lines + 1] = cur
        cur = ch
      else
        cur = trial
      end
    end
  end
  if #cur > 0 then lines[#lines + 1] = cur end
  return lines
end

-- 关于页：左侧或上方是应用封面，右侧或下方是名称、版本与说明
local function draw_about(ctx, g, W, H)
  local landscape = W > H
  local x = landscape and S.margin or S.lg
  local top = S.sm
  g:text(x, top + F.title.line_height // 2, ctx.i18n:t("about.title"),
    { font = F.title, valign = "middle" })

  local label = ctx.i18n:t("settings.back")
  local back_h = math.max(S.control, F.body.line_height + 2 * S.sm)
  local back
  if landscape then
    local bw = F.body:measure(label) + 3 * S.md
    back = { x = W - S.margin - bw, y = top, w = bw, h = back_h }
  else
    back = { x = x, y = H - S.margin - F.tiny.line_height - S.sm - back_h,
      w = W - 2 * x, h = back_h }
  end
  geo.back = back
  g:rect(back.x, back.y, back.w, back.h, { fill = true, radius = S.radius })
  g:text(back.x + back.w // 2, back.y + back.h // 2, label,
    { font = F.body, align = "center", valign = "middle", color = 0 })

  -- 封面按原尺寸画（不缩放，走最快的一档）
  local cover_w, cover_h = 400, 280
  local cy = top + F.title.line_height + S.md
  local cx = landscape and S.margin or math.max(S.lg, (W - cover_w) // 2)
  local img = ctx.package:image("calc_cover")
  local has_img = img ~= nil
  if has_img then g:image(img, cx, cy) end

  local tx, tw, ty = cx, W - 2 * S.lg, cy + (has_img and cover_h or 0) + S.md
  if landscape then
    tx = cx + cover_w + S.lg
    tw = W - tx - S.margin
    ty = cy
  end

  g:text(tx, ty + F.title.line_height // 2, ctx.i18n:t("about.name"),
    { font = F.title, valign = "middle" })
  ty = ty + F.title.line_height + S.xs
  g:text(tx, ty + F.body.line_height // 2, ctx.i18n:t("about.version"),
    { font = F.body, valign = "middle" })
  ty = ty + F.body.line_height + S.sm
  for _, line in ipairs(wrap_lines(ctx.i18n:t("about.desc"), F.small, tw)) do
    g:text(tx, ty + F.small.line_height // 2, line, { font = F.small, valign = "middle" })
    ty = ty + F.small.line_height
  end
end

function M.draw(ctx, g)
  CUR_CTX = ctx
  -- 首帧要栅格化几十个字形，单独申请更长的时限（之后每帧就快了）
  if first_draw and ctx.budget and ctx.budget.extend then
    first_draw = false
    ctx.budget:extend()
  end
  local W, H = g:size()
  g:clear(0)
  build(ctx, W, H)
  if st.screen == "about" then
    draw_about(ctx, g, W, H)
    draw_watermark(ctx, g)
    return
  end
  if st.screen == "settings" then
    draw_settings(ctx, g, W, H)
    draw_watermark(ctx, g)
    return
  end
  draw_display(ctx, g, geo.disp)
  for _, r in ipairs(key_rects) do draw_key(ctx, g, r) end
  -- 反白的那一格：方向已经变了就按按下时的位置补画
  if pressed_rect and pressed_landscape ~= geo.landscape then
    local saved = st.pressed
    st.pressed = nil
    draw_key(ctx, g, pressed_rect)
    st.pressed = saved
  end
  draw_watermark(ctx, g)
end

local function hit_key(x, y)
  for i, r in ipairs(key_rects) do
    if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then return i, r end
  end
  return nil
end

local function tap_settings(ctx, x, y)
  for _, item in ipairs(geo.rows or {}) do
    for j = 1, #item.row.options do
      local br = item[j]
      if br and x >= br.x and x < br.x + br.w and y >= br.y and y < br.y + br.h then
        if item.row.id == "set_dp" then
          st.fixed_dp = item.row.options[j].v
        elseif item.row.id == "set_keep" then
          st.keep_input = item.row.options[j].v
        elseif item.row.id == "set_page" then
          st.set_page = item.row.options[j].v
        elseif item.row.id == "set_group" then
          st.grouping = item.row.options[j].v
        elseif item.row.id == "set_hints" then
          st.key_hints = item.row.options[j].v
        elseif item.row.id == "set_about" then
          st.screen = "about"
          ctx:invalidate()
          return true
        elseif item.row.id == "set_start" then
          st.start_orient = item.row.options[j].v
          -- 选完立刻按新方向转过去（支持旋转的机型）
          if ctx.screen.set_orientation and ctx.screen.orientation ~= st.start_orient then
            ctx.screen:set_orientation(st.start_orient)
          end
        elseif item.row.id == "set_display" then st.prefer_exact = j == 1
        elseif item.row.id == "set_format" then st.as_decimal = j == 2
        elseif item.row.id == "set_radical" then st.radical_exact = j == 1
        elseif item.row.id == "set_unit" then st.deg = j == 1
        else st.sig = item.row.options[j].v end
        -- 改完设置，已有结果按新偏好重新显示
        if st.result and st.shown ~= "none" then
          st.percent = false
          if st.as_decimal or not st.prefer_exact or not Fmt.has_exact(st.result) then
            st.shown = "decimal"
          elseif not st.radical_exact and Fmt.is_radical(st.result) then
            st.shown = "decimal"
          else
            st.shown = "exact"
          end
        end
        save_state(ctx)
        ctx:invalidate()
        return true
      end
    end
  end
  local br = geo.back
  if br and x >= br.x and x < br.x + br.w and y >= br.y and y < br.y + br.h then
    st.screen = "calc"
    save_state(ctx)
    ctx:invalidate()
    return true
  end
  return true
end

function M.input(ctx, ev)
  if ev.type == "key" then
    if ev.phase ~= "up" then return true end
    if ev.key == "back" then
      if st.screen == "settings" then
        st.screen = "calc"
        save_state(ctx)
        ctx:invalidate()
        return true
      end
      if st.result or #st.tokens > 0 then
        backspace()
        ctx:invalidate()
        return true
      end
      return false
    end
    if #key_rects == 0 then return true end
    local cols = geo and geo.landscape and 8 or 4
    local n = #key_rects
    if ev.key == "up" or ev.key == "down" then
      st.sel = ((st.sel - 1 + (ev.key == "down" and cols or -cols)) % n + n) % n + 1
      ctx:invalidate()
      return true
    end
    if ev.key == "left" or ev.key == "right" then
      st.sel = math.max(1, math.min(st.sel + (ev.key == "right" and 1 or -1), n))
      ctx:invalidate()
      return true
    end
    if st.sel > n then st.sel = 1 end
    local target = key_rects[st.sel]
  if target then
    local id = target.id
    press_feedback(ctx, id)
    ctx:invalidate()
    ctx:after(180, function()
      local mode = do_key(ctx, id)
      ctx:invalidate(mode == "full" and "full" or nil)
    end)
  end
    return true
  end
  if ev.phase ~= "up" then return true end
  local x, y = ev.x, ev.y
  if st.screen == "about" then
    if ev.gesture == "tap" or ev.gesture == "double_tap" then
      st.screen = "settings"
      ctx:invalidate()
    end
    return true
  end
  if st.screen == "settings" then
    if ev.gesture == "tap" or ev.gesture == "double_tap" then return tap_settings(ctx, x, y) end
    return true
  end
  if st.screen == "calc" and ev.gesture ~= "tap" and ev.gesture ~= "double_tap" then return true end
  if st.screen ~= "calc" then return true end
  if geo.set and x >= geo.set.x and x < geo.set.x + geo.set.w and y >= geo.set.y and y < geo.set.y + geo.set.h then
    if ev.gesture == "tap" then
      st.screen = "settings"
      save_state(ctx)
      ctx:invalidate()
    end
    return true
  end
  if (geo.rot and x >= geo.rot.x and x < geo.rot.x + geo.rot.w and y >= geo.rot.y and y < geo.rot.y + geo.rot.h)
    or (geo.full and x >= geo.full.x and x < geo.full.x + geo.full.w and y >= geo.full.y and y < geo.full.y + geo.full.h) then
    if ev.gesture == "tap" then toggle_orientation(ctx) end
    return true
  end
  local i, r = hit_key(x, y)
  if r then
    local id = r.id
    press_feedback(ctx, id, r, geo.landscape)
    -- 先只画反白（与屏幕上原来的内容合并），再推结果
    ctx:invalidate()
    ctx:after(180, function()
      local mode = do_key(ctx, id)
      ctx:invalidate(mode == "full" and "full" or nil)
    end)
  end
  local _ = i
  return true
end

function M.leave(ctx)
  save_state(ctx)
end

return M
