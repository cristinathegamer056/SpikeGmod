-- Tiny test runner: discovers tests/lua/test_*.lua (each returns {name = fn}),
-- runs each with pcall, prints PASS/FAIL, exits non-zero on any failure.
local dir = arg and arg[1] or "tests/lua"
local p = io.popen('dir /b "' .. dir:gsub("/", "\\") .. '\\test_*.lua" 2>nul')
local files = {}
for line in p:lines() do files[#files + 1] = line end
p:close()
table.sort(files)

local pass, fail = 0, 0
for _, f in ipairs(files) do
  local chunk, err = loadfile(dir .. "/" .. f)
  if not chunk then
    fail = fail + 1
    print("FAIL " .. f .. " (load): " .. tostring(err))
  else
    local ok, tests = pcall(chunk)
    if not ok or type(tests) ~= "table" then
      fail = fail + 1
      print("FAIL " .. f .. " (run): " .. tostring(tests))
    else
      local names = {}
      for n in pairs(tests) do names[#names + 1] = n end
      table.sort(names)
      for _, n in ipairs(names) do
        local ok2, e = pcall(tests[n])
        if ok2 then
          pass = pass + 1
          print("PASS " .. f .. ": " .. n)
        else
          fail = fail + 1
          print("FAIL " .. f .. ": " .. n .. " -- " .. tostring(e))
        end
      end
    end
  end
end
print(string.format("%d passed, %d failed", pass, fail))
os.exit(fail == 0 and 0 or 1)
