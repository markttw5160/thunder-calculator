-- 结果排版：精确值 → 排版节点，再用 g 画出分数线与根号。
local Math = require("app.math")

local M = {}

local function txt(s, style) return { t = "text", s = s, style = style or "num" } end
local function row(items) return { t = "row", items = items } end
M.text = txt
M.row = row

-- fonts = { num = 主字体, small = 分数线上下用的字体 }
local function font_of(node, fonts)
  if node.t == "text" and node.style == "small" then return fonts.small end
  return fonts.num
end

-- 分数线上下留的空：至少 4 像素，字号大时跟着长
function M.frac_gap(fonts)
  return math.max(4, fonts.small.line_height // 6)
end

function M.width(node, fonts)
  local t = node.t
  if t == "text" then return font_of(node, fonts):measure(node.s) end
  if t == "row" then
    local w = 0
    for _, it in ipairs(node.items) do w = w + M.width(it, fonts) end
    return w
  end
  if t == "frac" then
    return math.max(M.width(node.num, fonts), M.width(node.den, fonts)) + math.max(fonts.small:measure("0") // 2, 6)
  end
  if t == "sqrt" then
    local sign = node.deg == "3" and "∛" or "√"
    return fonts.num:measure(sign) + M.width(node.inner, fonts)
  end
  return 0
end

function M.height(node, fonts)
  local t = node.t
  if t == "text" then return font_of(node, fonts).line_height end
  if t == "row" then
    local h = 0
    for _, it in ipairs(node.items) do h = math.max(h, M.height(it, fonts)) end
    return h
  end
  if t == "frac" then
    -- 分子/分母可能是根号节点（比 small 字体高），高度按实际节点算
    local nh, dh = M.height(node.num, fonts), M.height(node.den, fonts)
    return nh + dh + 2 * M.frac_gap(fonts)
  end
  if t == "sqrt" then
    -- 根号和被开方数在 draw 里统一下移 lh//5，高度要把这段算进去，
    -- 否则外框偏上、分数线会压住被开方数
    return math.max(fonts.num.line_height, M.height(node.inner, fonts)) + fonts.num.line_height // 5
  end
  return 0
end

function M.draw(g, node, x, y, fonts, color)
  local t = node.t
  if t == "text" then
    g:text(x, y, node.s, { font = font_of(node, fonts), valign = "middle", color = color })
    return
  end
  if t == "row" then
    local cx = x
    for _, it in ipairs(node.items) do
      M.draw(g, it, cx, y, fonts, color)
      cx = cx + M.width(it, fonts)
    end
    return
  end
  if t == "frac" then
    local w = M.width(node, fonts)
    local nw, dw = M.width(node.num, fonts), M.width(node.den, fonts)
    local gap = M.frac_gap(fonts)
    local nh, dh = M.height(node.num, fonts), M.height(node.den, fonts)
    -- 分数线居中，分子整体在线上方、分母在线下方，各自按真实高度让开，不重叠
    local ny = y - gap - nh // 2
    local dy = y + gap + dh // 2
    M.draw(g, node.num, x + (w - nw) // 2, ny, fonts, color)
    M.draw(g, node.den, x + (w - dw) // 2, dy, fonts, color)
    g:rect(x + 1, y - 1, w - 2, 2, { fill = true, color = color })
    return
  end
  if t == "sqrt" then
    local sign = node.deg == "3" and "∛" or "√"
    local sw = fonts.num:measure(sign)
    local lh = fonts.num.line_height
    local shift = lh // 5            -- 根号与被开方数一起下移，让根号的下钩居中
    local iw = M.width(node.inner, fonts)
    g:text(x, y + shift, sign, { font = fonts.num, valign = "middle", color = color })
    -- 横线紧贴被开方数的上沿
    local bar = y + shift - lh // 2 - 1
    g:rect(x + sw - 6, bar, iw + 6, 2, { fill = true, color = color })
    M.draw(g, node.inner, x + sw, y + shift, fonts, color)
    return
  end
end

-- ── 精确值 → 节点 ─────────────────────────────────────────────
local function pi_text(k)
  if k == 0 then return nil end
  if k == 1 then return "π" end
  return "π" .. tostring(k)
end

local function abs(x) return x < 0 and -x or x end
-- 32 位整数的安全范围：超出说明整数已经环绕，不能再拿去显示
local function is_safe(v)
  return type(v) == "number" and v == v and abs(v) <= 2000000000
end

-- (n/d)·√r·π^k 写成课本上的样子；小数以外的形式一律精确。
function M.exact(a)
  if type(a) ~= "table" then return nil end
  if type(a.r) ~= "number" or a.r <= 0 then return nil end
  if type(a.n) ~= "number" or type(a.d) ~= "number" or a.d == 0 then return nil end
  local n, d, k = a.n, a.d, a.k or 0
  if n == 0 then return txt("0") end
  local out, inside = Math.sqrt_parts(a.r)
  if not out then return nil end
  local coef = n * out
  if not is_safe(coef) then
    coef = nil
  end
  if coef == nil then return nil end
  local sqrt_node = inside ~= 1 and { t = "sqrt", deg = "2", inner = txt(tostring(inside)) } or nil

  local function numerator(c)
    local its = {}
    local ac = abs(c)
    if sqrt_node and ac == 1 then
      if c < 0 then its[#its + 1] = txt("-") end   -- 系数是 ±1 时只留负号
    else
      its[#its + 1] = txt(tostring(c))
    end
    if sqrt_node then its[#its + 1] = sqrt_node end
    local p = pi_text(k)
    if p then its[#its + 1] = txt(p) end
    return row(its)
  end

  if d == 1 then return numerator(coef) end
  -- 分母原样显示：分数就是 10/9，绝不能再开方（9 开方成 3 会把 10/9 变成 10/3）
  local den = txt(tostring(d), "small")
  return { t = "frac", num = numerator(coef), den = den }
end

return M
