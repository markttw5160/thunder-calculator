-- 精确值引擎：有理数 + 二次根式 + π 的整数幂，全部精确化简后再给数值。
-- 一张值表记作 (n / d)·√r·π^k：
--   n = 分子（整数）, d = 分母（正整数）, r = 根号下的无平方因子整数（无根号时为 1）,
--   k = π 的幂次（没有 π 时为 0）, v = 数值, r = 0 表示无效。
-- 只保留数值时不同时带精确形式（r = nil）。
local M = {}
local floor, abs, sqrt, log, exp, pi, huge = math.floor, math.abs, math.sqrt, math.log, math.exp, math.pi, math.huge
local sin, cos, tan, asin, acos, atan = math.sin, math.cos, math.tan, math.asin, math.acos, math.atan

local RMAX = 900000        -- 根号下的整数上限
local KMAX = 8             -- π 的幂次上限
-- 设备是 32 位整数：超过约 21 亿会静默环绕成负数。
-- 分数的分子/分母必须在连乘之前守住上限，否则 10÷3÷3÷3… 的分母会突然变负。
local IMAX = 2000000000

local function gcd(a, b)
  a, b = abs(a), abs(b)
  while b ~= 0 do a, b = b, a % b end
  return a
end
M.gcd = gcd

local PRIMES = {2,3,5,7,11,13,17,19,23,29,31,37,41,43,47,53,59,61,67,71,73,79,83,89,97,
  101,103,107,109,113,127,131,137,139,149,151,157,163,167,173,179,181,191,193,197,199,
  211,223,227,229,233,239,241,251,257,263,269,271,277,281,283,293,307,311,313,317,331,
  337,347,349,353,359,367,373,379,383,389,397,401,409,419,421,431,433,439,443,449,457,
  461,463,467,479,487,491,499,503,509,521,523,541,547,557,563,569,571,577,587,593,599,
  601,607,613,617,619,631,641,643,647,653,659,661,673,677,683,691,701,709,719,727,733,
  739,743,751,757,761,769,773,787,797,809,811,821,823,827,829,839,853,857,859,863,877,
  881,883,887,907,911,919,929,937,941,947,953,967,971,977,983,991,997}

local function isqrt(v)
  if v < 0 then return nil end
  local s = floor(sqrt(v) + 0.5)
  for k = s - 2, s + 2 do
    if k >= 0 and k * k == v then return k end
  end
  return nil
end
M.isqrt = isqrt

-- K = out² · inside，inside 无平方因子。
function M.sqrt_parts(K)
  if type(K) ~= "number" or K ~= K or K < 0 then return nil end
  K = math.floor(K + 0.5)
  local out, inside = 1, K
  for _, p in ipairs(PRIMES) do
    if p * p > inside then break end
    while inside % (p * p) == 0 do
      inside = inside // (p * p)
      out = out * p
    end
  end
  -- 素数表只到 997：更大的平方因子（如 1013²）也要提出来，否则 √ 化简不彻底
  local s = isqrt(inside)
  while s and s > 1 do
    inside = inside // (s * s)
    out = out * s
    s = isqrt(inside)
  end
  return out, inside
end


local function log10(x) if x <= 0 then return 0 end return log(x) / log(10) end

-- 先约分再乘：两个分数相乘时，交叉约分能把中间结果压到上限以内
local function safe_mul(a, b)
  if type(a) ~= "number" or type(b) ~= "number" then return nil end
  if a == 0 or b == 0 then return 0 end
  if abs(a) > IMAX or abs(b) > IMAX then
    -- 试着先约掉一点再乘，免得直接溢出
    if abs(a) > abs(b) then a, b = b, a end
    if b % a == 0 then
      local q = b // a
      if abs(a) <= 46340 and abs(a) * q <= IMAX then return a * q end
    end
    return nil
  end
  local r = a * b
  if r ~= r or r == huge or abs(r) > IMAX then return nil end
  if a ~= 0 and r // a ~= b then return nil end   -- 溢出后回不去，判定为失败
  return r
end

local function radu(n, d)
  if d < 0 then n, d = -n, -d end
  local g = gcd(n, d)
  if g > 1 then n, d = n // g, d // g end
  return n, d
end

function M.int(n) return { n = n, d = 1, r = 1, k = 0, v = n + 0.0 } end

-- 把键盘输入的十进制文字变成精确有理数：整数 → n/1，小数 → 去掉小数点再约分
function M.from_text(s)
  if type(s) ~= "string" then return M.int(0) end
  s = s:gsub("%s", "")
  if s == "" or s == "." then return M.int(0) end
  local sign, body = 1, s
  if body:sub(1, 1) == "-" then sign = -1 body = body:sub(2) end
  local dot = body:find("%.", 1, true)
  if not dot then
    local n = tonumber(body)
    if not n or n ~= n then return M.num(0 / 0) end
    return M.int(sign * n)
  end
  local ip, fp = body:sub(1, dot - 1), body:sub(dot + 1)
  if ip == "" then ip = "0" end
  if fp == "" then fp = "0" end
  local digits = ip .. fp
  local n = tonumber(digits)
  if not n or n ~= n then return M.num(0 / 0) end
  if #fp > 9 then
    -- 小数位太多，分母会超过 32 位整数上限：只能当浮点
    return M.make(sign * n, 10 ^ #fp, 1, 0)
  end
  local d = 10 ^ #fp
  if n > IMAX or d > IMAX then
    -- 太长的小数：只能当浮点
    return M.num(sign * (tonumber(body) or 0))
  end
  return M.make(sign * n, d, 1, 0)
end
function M.num(v) return { v = v + 0.0 } end
-- 能当精确值参与运算：r、n、d 都是合法数字
local function is_pure(a)
  return a ~= nil and type(a.r) == "number" and a.r > 0
    and type(a.n) == "number" and type(a.d) == "number" and a.d ~= 0
end

function M.nan() return { n = 0, d = 1, r = 0, k = 0, v = 0 / 0 } end
function M.isnan(a) return a == nil or a.r == 0 end
function M.valid(a) return a ~= nil and a.r ~= 0 and a.v == a.v end

local function pival(k) if k == 0 then return 1 end return pi ^ k end

-- 规范值：√r 提出平方因子并入分子，约分，重算数值。
function M.make(n, d, r, k, v)
  if type(n) ~= "number" or type(d) ~= "number" or n ~= n or d ~= d then
    return { v = (v or 0 / 0) + 0.0 }
  end
  if d == 0 then return M.nan() end
  if not r or r <= 0 then return { v = (v or 0 / 0) + 0.0 } end
  k = k or 0
  if abs(k) > KMAX then return { v = (v or 0 / 0) + 0.0 } end
  if r > RMAX then return { v = (v or 0 / 0) + 0.0 } end
  local out, inside = M.sqrt_parts(r)
  if out and out ~= 1 then
    local t = safe_mul(n, out)
    if not t then return { v = (v or 0 / 0) + 0.0 } end
    n = t
  end
  if abs(n) > IMAX or abs(d) > IMAX then return { v = (v or 0 / 0) + 0.0 } end
  local a, b = radu(n, d)
  if a == 0 then k = 0 end
  local val = a * sqrt(inside) / b * pival(k)
  return { n = a, d = b, r = inside, k = k, v = val, real = true }
end

-- 精确值 (n/d)√r·π^k
function M.ex(n, d, r, k) return M.make(n, d, r, k) end

function M.renum(t)
  if type(t) ~= "table" then return M.nan() end
  if is_pure(t) then t.v = t.n * sqrt(t.r) / t.d * pival(t.k or 0) end
  return t
end

function M.mul(a, b)
  if M.isnan(a) or M.isnan(b) then return M.nan() end
  if is_pure(a) and is_pure(b) then
    -- 先交叉约分：a.n/b.d 与 b.n/a.d 各自约掉，中间结果才不会冲上 32 位上限
    local n1, d1 = a.n, a.d
    local n2, d2 = b.n, b.d
    local g1 = gcd(n1, d2)
    if g1 > 1 then n1, d2 = n1 // g1, d2 // g1 end
    local g2 = gcd(n2, d1)
    if g2 > 1 then n2, d1 = n2 // g2, d1 // g2 end
    local n = safe_mul(n1, n2)
    local d = safe_mul(d1, d2)
    local r = safe_mul(a.r, b.r)
    if n and d and r then
      local t = M.make(n, d, r, (a.k or 0) + (b.k or 0))
      if M.valid(t) then return t end
    end
    -- 精确形式撑不住了：退回浮点，但结果仍然是对的
    return M.num(a.v * b.v)
  end
  return M.num(a.v * b.v)
end

function M.div(a, b)
  if M.isnan(a) or M.isnan(b) then return M.nan() end
  if b.v == 0 then return M.nan() end
  if abs(a.v) > 1e15 or abs(b.v) > 1e15 then return M.num(a.v / b.v) end
  if is_pure(a) and is_pure(b) and b.n ~= 0 then
    -- (an/ad)√ar ÷ (bn/bd)√br = (an·bd)/(ad·bn) · √(ar·br)/br
    -- 先交叉约分，再用 safe_mul 守住 32 位上限
    local n1, d1 = a.n, a.d
    local n2, d2 = b.n, b.d
    local g1 = gcd(n1, n2)
    if g1 > 1 then n1, n2 = n1 // g1, n2 // g1 end
    local g2 = gcd(d2, d1)
    if g2 > 1 then d2, d1 = d2 // g2, d1 // g2 end
    local n = safe_mul(n1, d2)
    local d = safe_mul(d1, n2)
    local r = safe_mul(a.r, b.r)
    if n and d and r and d ~= 0 then
      local dd = safe_mul(d, b.r)
      if dd then
        local t = M.make(n, dd, r, (a.k or 0) - (b.k or 0))
        if t.r and t.r ~= 0 and t.v == t.v then return t end
      end
    end
  end
  return M.num(a.v / b.v)
end

function M.add(a, b)
  if M.isnan(a) or M.isnan(b) then return M.nan() end
  -- 直接相加会溢出/失去精度的极端值，交给浮点
  if abs(a.v) > 1e15 or abs(b.v) > 1e15 then return M.num(a.v + b.v) end
  if is_pure(a) and is_pure(b) and a.r == b.r and (a.k or 0) == (b.k or 0) then
    -- 通分：分子 a.n·b.d + b.n·a.d，分母 a.d·b.d，全程守 32 位上限
    local p1 = safe_mul(a.n, b.d)
    local p2 = safe_mul(b.n, a.d)
    local d = safe_mul(a.d, b.d)
    -- 两项都在上限内不代表它们的和也在：先看绝对值和
    if p1 and p2 and d and abs(p1) + abs(p2) <= IMAX then
      local t = M.make(p1 + p2, d, a.r, a.k or 0)
      if M.valid(t) then return t end
    end
  end
  return M.num(a.v + b.v)
end

-- 把精确值拆成 (ap/ad + (aq/aqd)√m) 的形式（不含 π）；无根号时 aq = 0。
function M.split_quad(v)
  if M.isnan(v) or (v.k or 0) ~= 0 then return nil end
  -- v.r 为 nil 说明这是纯数值（没有精确形式），不能拆成二次根式
  if type(v.r) ~= "number" or v.r <= 0 or v.n == nil or v.d == nil then return nil end
  if v.r == 1 then return v.n, v.d, 0, 1, 1 end
  local out, inside = M.sqrt_parts(v.r)
  if not out then return nil end
  return 0, 1, v.n * out, v.d, inside
end

-- 两个值相除：都能写进同一个二次根式域时给精确值，否则返回 nil 交给浮点。
function M.div_quad(a, b)
  if M.isnan(a) or M.isnan(b) then return nil end
  local ap, ad, aq, aqd, am = M.split_quad(a)
  if not ap then return nil end
  local bp, bd, bq, bqd, bm = M.split_quad(b)
  if not bp then return nil end
  local m
  if bq ~= 0 then m = bm elseif aq ~= 0 then m = am else m = 1 end
  if aq ~= 0 and am ~= m then return nil end
  if bq ~= 0 and bm ~= m then return nil end
  if m == 1 then return M.div(a, b) end
  -- 1/(p + q√m) = (p − q√m) / (p² − q²m)
  -- 四次方很容易冲出 32 位，先估算规模，超出就交给浮点
  if abs(bp) > 30000 or abs(bqd) > 30000 or abs(bq) > 180 or abs(bd) > 180 or m > 30000 then
    return nil
  end
  local den = bp * bp * bqd * bqd - bq * bq * bd * bd * m
  if den == 0 or den ~= den then return nil end
  local inv = M.add(M.make(bp * bqd * bqd, den, 1, 0), M.make(-bq * bd * bd, den, m, 0))
  if not inv then return nil end
  local num = M.add(M.make(ap, ad, 1, 0), M.make(aq, aqd, m, 0))
  if not num then return nil end
  local res = M.mul(num, inv)
  if res.r then return res end
  return nil
end

function M.neg(a)
  if M.isnan(a) then return M.nan() end
  if is_pure(a) then return M.make(-a.n, a.d, a.r, a.k or 0) end
  return M.num(-a.v)
end

function M.sub(a, b)
  if M.isnan(a) or M.isnan(b) then return M.nan() end
  return M.add(a, M.neg(b))
end

function M.inv(a)
  if M.isnan(a) then return M.nan() end
  if is_pure(a) then
    if a.n == 0 then return M.nan() end
    -- 1/(n√r/d) = d/(n·r) · √r
    local den = safe_mul(a.n, a.r)
    if den and den ~= 0 then return M.make(a.d, den, a.r, -(a.k or 0)) end
  end
  return M.num(1 / a.v)
end

function M.val(a)
  if type(a) ~= "table" then return 0 / 0 end
  if is_pure(a) then return a.n * sqrt(a.r) / a.d * pival(a.k or 0) end
  return a.v
end

-- 平方根：只在开得尽时保持精确。
function M.sqrt(a)
  if M.isnan(a) or a.v < 0 then return M.nan() end
  if is_pure(a) then
    if a.n == 0 then return M.int(0) end
    if a.n < 0 then return M.nan() end
    local k = a.k or 0
    -- √(n/d)：先把 n·d 的平方因子提出来，开不尽就保留根号（√8 = 2√2）
    if a.r == 1 and k % 2 == 0 then
      local nd = safe_mul(a.n, a.d)
      if nd then
        local out, inside = M.sqrt_parts(nd)
        if out then
          local t = M.make(out, a.d, inside, k // 2)
          if M.valid(t) then return t end
        end
      end
    end
  end
  -- 带根号的值再开方不是二次根式（四次根），只能给小数
  return M.num(sqrt(a.v))
end

function M.cbrt(a)
  if M.isnan(a) then return M.nan() end
  local v = a.v
  local s = v < 0 and -1 or 1
  local av = abs(v)
  -- 先估一个立方根，再在附近核对：覆盖到 32 位整数范围
  local est = floor(av ^ (1 / 3) + 0.5)
  for k = est - 2, est + 2 do
    if k >= 0 and k * k * k == floor(av + 0.5) then return M.int(s * k) end
  end
  for i = 0, 200 do
    if i * i * i == floor(av + 0.5) then return M.int(s * i) end
  end
  return M.num(s * av ^ (1 / 3))
end

-- ── 三角与对数：只在与课本例题相同的角度上保持精确 ──────────────
local DEG = {
  [0] = { 0, 1, 1 }, [30] = { 1, 2, 1 }, [45] = { 1, 2, 2 }, [60] = { 1, 2, 3 }, [90] = { 1, 1, 1 },
}
local function deg_key(x)
  local t = (x % 360 + 360) % 360
  local near = floor(t / 15 + 0.5) * 15
  if abs(t - near) > 1e-9 then return nil end
  return near % 360
end

local SIN_VAL = {
  [0] = { 0, 1, 1 }, [30] = { 1, 2, 1 }, [45] = { 1, 2, 2 }, [60] = { 1, 2, 3 }, [90] = { 1, 1, 1 },
  [120] = { 1, 2, 3 }, [135] = { 1, 2, 2 }, [150] = { 1, 2, 1 }, [180] = { 0, 1, 1 },
  [210] = { -1, 2, 1 }, [225] = { -1, 2, 2 }, [240] = { -1, 2, 3 }, [270] = { -1, 1, 1 },
  [300] = { -1, 2, 3 }, [315] = { -1, 2, 2 }, [330] = { -1, 2, 1 },
}
local COS_VAL = {
  [0] = { 1, 1, 1 }, [30] = { 1, 2, 3 }, [45] = { 1, 2, 2 }, [60] = { 1, 2, 1 }, [90] = { 0, 1, 1 },
  [120] = { -1, 2, 1 }, [135] = { -1, 2, 2 }, [150] = { -1, 2, 3 }, [180] = { -1, 1, 1 },
  [210] = { -1, 2, 3 }, [225] = { -1, 2, 2 }, [240] = { -1, 2, 1 }, [270] = { 0, 1, 1 },
  [300] = { 1, 2, 1 }, [315] = { 1, 2, 2 }, [330] = { 1, 2, 3 },
}

local function from_tri(tbl, deg)
  if not tbl then return nil end
  return M.make(tbl[1], tbl[2], tbl[3], 0)
end

function M.sin(a, deg)
  if M.isnan(a) then return M.nan() end
  if is_pure(a) and (a.k or 0) == 0 then
    if deg then
      local key = deg_key(a.n / a.d)
      local v = key and SIN_VAL[key]
      if v then return from_tri(v, true) end
    else
      -- 弧度：0、±π/6、±π/4、±π/3、±π/2 的倍数认不出来（π 已经进了数值），只认 0
      if a.n == 0 then return M.int(0) end
    end
  end
  return M.num(sin(deg and a.v * pi / 180 or a.v))
end

function M.cos(a, deg)
  if M.isnan(a) then return M.nan() end
  if is_pure(a) and (a.k or 0) == 0 then
    if deg then
      local key = deg_key(a.n / a.d)
      local v = key and COS_VAL[key]
      if v then return from_tri(v, true) end
    else
      if a.n == 0 then return M.int(1) end
    end
  end
  return M.num(cos(deg and a.v * pi / 180 or a.v))
end

function M.tan(a, deg)
  if M.isnan(a) then return M.nan() end
  local s = M.sin(a, deg)
  local c = M.cos(a, deg)
  if is_pure(c) and c.n == 0 then return M.nan() end
  if is_pure(s) and is_pure(c) then
    -- tan30 = √3/3，tan60 = √3，tan45 = 1：比值本身就精确
    return M.div(s, c)
  end
  return M.num(tan(deg and a.v * pi / 180 or a.v))
end

local function inv_tri_deg(v, kind, deg)
  -- asin/acos 的精确结果：30、45、60、90 度
  if not deg then return nil end
  if kind == "asin" then
    if v == 0 then return M.int(0) end
    if abs(v - 0.5) < 1e-12 then return M.int(30) end
    if abs(v + 0.5) < 1e-12 then return M.int(-30) end
    if abs(v - 1) < 1e-12 then return M.int(90) end
    if abs(v + 1) < 1e-12 then return M.int(-90) end
  else
    if abs(v - 0.5) < 1e-12 then return M.int(60) end
    if abs(v - 1) < 1e-12 then return M.int(0) end
    if abs(v + 1) < 1e-12 then return M.int(180) end
    if v == 0 then return M.int(90) end
  end
  return nil
end

function M.asin(a, deg)
  if M.isnan(a) or abs(a.v) > 1 then return M.nan() end
  local exact = inv_tri_deg(a.v, "asin", deg)
  if exact then return exact end
  local r = asin(a.v)
  return deg and M.num(r * 180 / pi) or M.num(r)
end

function M.acos(a, deg)
  if M.isnan(a) or abs(a.v) > 1 then return M.nan() end
  local exact = inv_tri_deg(a.v, "acos", deg)
  if exact then return exact end
  local r = acos(a.v)
  return deg and M.num(r * 180 / pi) or M.num(r)
end

function M.atan(a, deg)
  if M.isnan(a) then return M.nan() end
  if deg then
    if a.v == 0 then return M.int(0) end
    if a.v == 1 then return M.int(45) end
    if a.v == -1 then return M.int(-45) end
  end
  local r = atan(a.v)
  return deg and M.num(r * 180 / pi) or M.num(r)
end

function M.ln(a)
  if M.isnan(a) or a.v <= 0 then return M.nan() end
  local v = a.v
  if is_pure(a) and (a.k or 0) == 0 and abs(v - 1) < 1e-12 then return M.int(0) end
  return M.num(log(v))
end

function M.lg(a)
  if M.isnan(a) or a.v <= 0 then return M.nan() end
  local v = a.v
  local e = floor(log(v) / log(10) + 0.5)
  if abs(e) <= 18 then
    local p = 10 ^ e
    if p == v or (p ~= 0 and abs(p - v) <= 1e-9 * abs(p)) then return M.int(e) end
  end
  return M.num(log(v) / log(10))
end

function M.fact(a)
  if M.isnan(a) or not is_pure(a) or (a.k or 0) ~= 0 then return M.nan() end
  local v = a.n / a.d
  if v < 0 or v ~= floor(v) then return M.nan() end
  if v > 170 then return M.num(huge) end
  if v > 12 then
    -- 13! 起就超出 32 位整数：用浮点连乘，避免整数环绕出错值
    local p = 1.0
    for i = 2, v do p = p * i end
    return M.num(p)
  end
  -- 12! 以内都是整数，精确
  local p = 1
  for i = 2, v do p = p * i end
  return M.int(p)
end

function M.pow(a, b)
  if M.isnan(a) or M.isnan(b) then return M.nan() end
  if is_pure(b) and b.d == 1 and (b.k or 0) == 0 and a.v ~= 0 then
    local k = b.n
    if abs(k) <= 64 then
      if k == 0 then return M.int(1) end
      local acc = M.int(1)
      for _ = 1, abs(k) do acc = M.mul(acc, a) end
      if k < 0 then acc = M.inv(acc) end
      if M.valid(acc) then return acc end
    end
  end
  if a.v < 0 and b.v ~= floor(b.v) then return M.nan() end
  return M.num(a.v ^ b.v)
end

-- 把 π 放进数值之外：×10^k
function M.pow10(a, k)
  if M.isnan(a) then return M.nan() end
  if is_pure(a) then
    local t
    if k >= 0 then
      t = safe_mul(a.n, 10 ^ k)
      if t then t = M.make(t, a.d, a.r, a.k or 0) end
    else
      t = safe_mul(a.d, 10 ^ (-k))
      if t then t = M.make(a.n, t, a.r, a.k or 0) end
    end
    if t and M.valid(t) then return t end
  end
  return M.num(a.v * 10 ^ k)
end

-- ── 数值格式 ───────────────────────────────────────────────────
local function strip0(s)
  if s:find("%.") then
    s = s:gsub("0+$", "")
    s = s:gsub("%.$", "")
  end
  return s
end

-- 按有效数字格式化；指数用 E+n 的写法。
-- 给整数字部分加千分位（只影响显示）
function M.group_digits(s)
  local sign = ""
  if s:sub(1, 1) == "-" then sign, s = "-", s:sub(2) end
  local dot = s:find("%.")
  local int, frac = dot and s:sub(1, dot - 1) or s, dot and s:sub(dot) or ""
  local out = int:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  if out:sub(1, 1) == "," then out = out:sub(2) end
  return sign .. out .. frac
end

-- ── 十进制文本：有理数走整数长除法，每一位都精确 ──────────────
-- 设备的浮点是单精度（约 7 位有效数字），1/3 直接算会得到 0.33333334；
-- 分数用整数长除法求小数位，就能得到 0.3333333333。
-- 含开不尽的根号时先用连分数求出 √r ≈ p/q，再对 n·p / d·q 做长除法。
local LIM = 200000000     -- 长除法里 rem*10 不能超过 32 位整数上限

local function rational_decimal(n, d, sig, dp)
  if type(n) ~= "number" or type(d) ~= "number" or d == 0 then return nil end
  if n ~= floor(n) or d ~= floor(d) then return nil end
  if abs(n) > LIM or abs(d) > LIM then return nil end
  local neg = (n < 0) ~= (d < 0)
  local N, D = abs(n), abs(d)
  local ip = N // D
  local rem = N - ip * D
  local limit = (dp and dp > 0) and dp or nil

  local frac, nfrac = {}, 0
  local sigUsed = (ip ~= 0) and #tostring(ip) or 0
  local round_up = false
  while rem ~= 0 do
    if limit then
      if nfrac >= limit then
        round_up = (rem * 10) // D >= 5
        break
      end
    else
      if sigUsed >= sig then
        round_up = (rem * 10) // D >= 5
        break
      end
    end
    rem = rem * 10
    local q = rem // D
    rem = rem - q * D
    nfrac = nfrac + 1
    frac[nfrac] = q
    if not limit and (q ~= 0 or sigUsed > 0) then sigUsed = sigUsed + 1 end
  end

  -- 末位四舍五入，可能一路进位到整数部分
  if round_up then
    local i = nfrac
    while i >= 1 do
      if frac[i] < 9 then frac[i] = frac[i] + 1 break end
      frac[i] = 0
      i = i - 1
    end
    if i < 1 then ip = ip + 1 end
  end

  local parts = {}
  local nonzero = ip ~= 0
  for i = 1, nfrac do
    parts[i] = tostring(frac[i])
    if frac[i] ~= 0 then nonzero = true end
  end
  local s = tostring(ip)
  if nfrac > 0 then s = s .. "." .. table.concat(parts) end
  if not limit then s = strip0(s) end
  if neg and nonzero then s = "-" .. s end
  return s
end

-- √r 的有理逼近（连分数收敛 p/q）。返回 p, q 与可靠的十进制位数。
local function sqrt_frac(r, limit)
  if type(r) ~= "number" or r <= 0 then return nil end
  local exact = isqrt(r)
  if exact then return exact, 1, 12 end
  local a0 = floor(sqrt(r))
  for _ = 1, 3 do
    if a0 * a0 > r then a0 = a0 - 1
    elseif (a0 + 1) * (a0 + 1) <= r then a0 = a0 + 1 end
  end
  local m0, d0, a = 0, 1, a0
  local p0, q0 = 1, 0
  local p1, q1 = a0, 1
  local bp, bq = p1, q1
  local deepest = 1
  for _ = 1, 64 do
    m0 = d0 * a - m0
    local dd = (r - m0 * m0) // d0
    if dd == 0 then break end
    d0 = dd
    a = (a0 + m0) // d0
    -- 先判断会不会超上限再乘，避免 32 位整数溢出后再比较
    if p1 > (limit - p0) // a or q1 > (limit - q0) // a then break end
    local p2, q2 = a * p1 + p0, a * q1 + q0
    p0, q0, p1, q1 = p1, q1, p2, q2
    bp, bq = p1, q1
    if q1 > 0 then deepest = floor(2 * log10(q1) - 0.5 * log10(r)) end
  end
  if bq <= 0 then return nil end
  return bp, bq, deepest
end

-- 含根号的值：n√r/d → (n·p)/(d·q)
local function radical_decimal(value, sig, dp)
  local n, d, r = value.n, value.d, value.r
  local an, ad = abs(n), abs(d)
  if an == 0 then return nil end
  local limit = LIM // math.max(an, ad)
  if limit < 1000 then return nil end
  local p, q, deepest = sqrt_frac(r, limit)
  if not p or not q or q == 0 then return nil end
  local want = (dp and dp > 0) and dp or sig
  if deepest < 1 then return nil end
  if want > deepest then want = deepest end
  -- 位数太少（例如 √2 只逼近到 3 位）时不如直接给浮点值，避免显示出假精度
  if want < 4 then return nil end
  return rational_decimal(n * p, d * q, want, dp)
end

function M.dec(value, sig, dp, err)
  sig = sig or 10
  if type(value) ~= "table" then return err or "错误" end
  if not M.valid(value) then return err or "错误" end
  if is_pure(value) and (value.k or 0) == 0 then
    if value.r == 1 then
      local s = rational_decimal(value.n, value.d, sig, dp)
      if s then return s end
    else
      local s = radical_decimal(value, sig, dp)
      if s then return s end
    end
  end
  if dp and dp > 0 then return M.fmt_fixed(value.v, dp, err) end
  -- 含 π 或逼近失败的值要过浮点：单精度只有约 7 位有效数字
  if sig > 7 then sig = 7 end
  return M.fmt(value.v, sig, err)
end

-- 固定小数位数（0 表示不固定）；末位四舍五入
function M.fmt_fixed(v, dp, err)
  if not v then return err or "错误" end
  if v ~= v then return err or "错误" end
  if dp == nil or dp <= 0 then return nil end
  -- 交给 C 库四舍五入：自己乘 10^n 再加 0.5 会在 0.999… 这类值上出错
  local s = string.format("%." .. dp .. "f", v)
  -- 负数舍入到 0 时不要留 "-0.00"
  if s:sub(1, 1) == "-" and tonumber(s) == 0 then s = s:sub(2) end
  return s
end

function M.fmt(v, sig, err)
  sig = sig or 10
  if not v then return err or "错误" end
  if v ~= v then return err or "错误" end
  if v == huge then return "∞" end
  if v == -huge then return "-∞" end
  if v == 0 then return "0" end
  local sign = ""
  if v < 0 then sign, v = "-", -v end
  -- 直接让 C 库把小数舍入到 sig 位有效数字：反复除以 10 会累积误差
  local s = string.format("%." .. (sig - 1) .. "e", v)
  local lead, rest, exs = s:match("^(%d)%.(%d+)e([-+]?%d+)$")
  if not lead then
    lead, exs = s:match("^(%d)e([-+]?%d+)$")
    rest = ""
  end
  if not lead then return err or "错误" end
  local digits = lead .. (rest or "")
  local ex = tonumber(exs) or 0
  while #digits < sig do digits = digits .. "0" end
  digits = strip0(digits)
  if digits == "" then return sign .. "0" end
  if ex >= sig - 1 or ex <= -sig then
    local head = digits:sub(1, 1)
    local tail = digits:sub(2)
    local out = head
    if tail ~= "" then out = out .. "." .. tail end
    return sign .. out .. "×10^" .. tostring(ex)
  end
  local out
  if ex >= 0 then
    if #digits <= ex + 1 then
      out = digits .. string.rep("0", ex + 1 - #digits)
    else
      out = digits:sub(1, ex + 1) .. "." .. digits:sub(ex + 2)
    end
  else
    out = "0." .. string.rep("0", -ex - 1) .. digits
  end
  return sign .. strip0(out)
end

return M
