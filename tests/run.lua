local test = dofile(vim.fs.dirname(arg[0]) .. "/bootstrap.lua")
test.run({ timeout = 150000 })
