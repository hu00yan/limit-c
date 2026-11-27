local t = {} for i = 1, 200000 do t[#t+1] = string.format("%d:%s", i, string.rep("x", i % 13)) end
local s = table.concat(t, ",") local c = 0 for w in s:gmatch("(%d+):x+") do c = c + #w end
local m = {} for i = 1, 200000 do local k = "k" .. (i % 5000) m[k] = (m[k] or 0) + i end
local keys = {} for k in pairs(m) do keys[#keys+1] = k end table.sort(keys)
print(c, #keys, s:len(), m["k42"])
