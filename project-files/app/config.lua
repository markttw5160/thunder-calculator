-- 尺寸表与字体表：整个应用的长度只从这里取，加上字体的行高。
local M = {}

local S = {
  xs = 4, sm = 8, md = 16, lg = 24, xl = 40,
  margin = 16,
  radius = 8, radius_lg = 16,
  line = 2, line_bold = 3,
  hit = 44, bar = 16,
  control = 48,
}
M.S = S

-- 任意字号（8–96）：用 ctx.fonts:size；没有可用的 TTF 时退回系统字体。
local function font_px(ctx, px, sample)
  local font
  if ctx.fonts.size then font = ctx.fonts:size(px, sample) end
  if font and font.px then return font end
  return px >= 28 and ctx.fonts.large or ctx.fonts.medium
end
M.font_px = font_px

-- 取样字符只放系统字体一定有的字形，避免某些机型缺字。
local DIGITS = "0123456789."
local PANEL = "0123456789.+-×÷()!π²√abcinostanlg"

-- 一个会话最多 32 种字号组合，所以只开真正要用的那几档。
-- 每档只带一个取样集合：数字档带符号，纯数字档更省。
local ROLE = {
  { "tiny", 18, PANEL },
  { "small", 24, PANEL },
  { "key_tiny", 24, PANEL },
  { "key_small", 28, PANEL },
  { "body", 30, PANEL },
  { "num", 32, PANEL },
  { "key", 34, PANEL },
  { "key_big", 40, PANEL },
  { "title", 38, PANEL },
  { "big", 48, PANEL },
  { "huge", 56, PANEL },
  { "giant", 72, PANEL },
}

function M.open(ctx, scale)
  local big = scale == "big"
  local cache = {}
  local F = {}

  -- 开一档字号；按「字号 + 取样字符」区分，不把纯数字字体当成带符号的用
  local function open(px, sample)
    px = math.max(8, math.min(96, px))
    sample = sample or PANEL
    local key = px .. "|" .. sample
    if cache[key] then return cache[key] end
    local f = font_px(ctx, px, sample)
    cache[key] = f
    return f
  end

  for _, spec in ipairs(ROLE) do
    local name, px, sample = spec[1], spec[2], spec[3]
    local size = big and math.min(96, px + 4) or px
    F[name] = open(size, sample)
  end

  -- 结果放不下时按宽度降字号：取样带符号，分数与根号才不会缺字
  local STEPS = { 44, 36, 30, 26, 22, 18 }
  F.__steps = STEPS
  F.__open = function(px) return open(px, PANEL) end
  F.__fit = function(text, max_w, start_px)
    local f = open(start_px, PANEL)
    if not f.px or f:measure(text) <= max_w then return f end
    for _, px in ipairs(STEPS) do
      if px < start_px then
        f = open(px, PANEL)
        if f:measure(text) <= max_w then return f end
      end
    end
    return f
  end
  return F
end

return M
