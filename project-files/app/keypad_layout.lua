-- 键盘布局：竖屏普通计算器、横屏科学计算器。每页是一列列的按键。
-- 键 id 决定按下后的动作；label 是显示的文字，style 决定字号与配色（数字 / 运算 / 函数）。
-- span 表示这个键横向占几格（不写就是 1 格）。
local M = {}

-- 竖屏：4 列 × 5 行
function M.portrait(opts)
  local function K(id, label, style, hint)
    return { id = id, label = label, style = style or "num", hint = hint }
  end
  local keys = {
    K("clear", "AC", "func", "clear.hint"),
    K("back", "DEL", "func", "del.hint"),
    K("pct", "%", "func", "pct.hint"),
    K("div", "÷", "op", "div.hint"),
    K("7", "7"), K("8", "8"), K("9", "9"),
    K("mul", "×", "op", "mul.hint"),
    K("4", "4"), K("5", "5"), K("6", "6"),
    K("sub", "-", "op", "sub.hint"),
    K("1", "1"), K("2", "2"), K("3", "3"),
    K("add", "+", "op", "add.hint"),
    K("sign", "±", "num", "sign.hint"),
    K("0", "0"),
    K("dot", ".", "num", "dot.hint"),
    K("eq", "=", "eq"),
  }
  return { keys = keys, cols = { 1, 1, 1, 1 }, mode = "portrait", page = 1, pages = 1 }
end

-- 横屏：8 列 × 5 行，40 格全部填满。
-- 左边 4 列是科学函数，右边 4 列是一整套数字键盘：0–9、小数点、正负号、四则运算和等号。
function M.science(deg, tr)
  local t = tr or function(k) return k end
  local function F(id, label, hint, style)
    return { id = id, label = label, hint = hint, style = style or "func" }
  end
  local function N(v) return { id = v, label = v, style = "num" } end
  local function B(id, label, hint, style)
    return { id = id, label = label, hint = hint, style = style or "fn" }
  end
  return {
    mode = "science",
    cols = { 1, 1, 1, 1, 1, 1, 1, 1 },
    keys = {
      -- 第 1 行：角度/弧度、基本三角函数；清除与括号
      F("toggle_unit", t(deg and "switch.deg" or "switch.rad"), "switch.unit"),
      F("sin", "sin", "sin.hint"),
      F("cos", "cos", "cos.hint"),
      F("tan", "tan", "tan.hint"),
      B("clear", "AC", "clear.hint"),
      B("back", "DEL", "del.hint"),
      B("lp", "("),
      B("div", "÷", "div.hint", "op"),

      -- 第 2 行：反三角函数、阶乘；7 8 9 乘
      F("asin", "sin-1", "asin.hint"),
      F("acos", "cos-1", "acos.hint"),
      F("atan", "tan-1", "atan.hint"),
      F("fact", "n!", "fact.hint"),
      N("7"), N("8"), N("9"),
      B("mul", "×", "mul.hint", "op"),

      -- 第 3 行：对数与根号；4 5 6 减
      F("ln", "ln", "ln.hint"),
      F("log", "lg", "log.hint"),
      F("sqrt", "√", "sqrt.hint"),
      F("cbrt", "3√", "cbrt.hint"),
      N("4"), N("5"), N("6"),
      B("sub", "-", "sub.hint", "op"),

      -- 第 4 行：乘方、倒数、π 与分数；1 2 3 加
      F("sq", "x²", "sq.hint"),
      F("pow", "x^y", "pow.hint"),
      F("recip", "1/x", "recip.hint"),
      F("pi", "π", "pi.hint"),
      N("1"), N("2"), N("3"),
      B("add", "+", "add.hint", "op"),

      -- 第 5 行：上次答案、百分号、e、右括号；0 小数点 正负号 等号
      F("ans", "ANS", "ans.hint"),
      F("pct", "%", "pct.hint"),
      F("e", "e", "e.hint"),
      B("rp", ")"),
      N("0"),
      B("dot", ".", "dot.hint"),
      B("sign", "±", "sign.hint"),
      { id = "eq", label = "=", style = "eq" },
    },
  }
end

return M
