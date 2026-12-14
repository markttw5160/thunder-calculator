-- 入口：全部逻辑在 app/calc.lua。
local Calc = require("app.calc")

function on_load(ctx) Calc.load(ctx) end
function on_draw(ctx, g) Calc.draw(ctx, g) end
function on_input(ctx, ev) return Calc.input(ctx, ev) end
function on_leave(ctx) Calc.leave(ctx) end
