return function(t, modules)
	local GlobalBoard = modules.GlobalBoard

	-- Pretend data stores that behave like the real ones: whole numbers only, and a number of failures you can set.
	local function world()
		local w = { stores = {}, writes = 0, reads = 0, fail = 0, now = 1_700_000_000 }
		local function tryFail()
			if w.fail > 0 then
				w.fail -= 1
				error("the data store is having a bad day")
			end
		end
		function w.open(name: string)
			local data = w.stores[name] or {}
			w.stores[name] = data
			return {
				UpdateAsync = function(_, key, change)
					w.writes += 1
					tryFail()
					local new = change(data[key])
					if new ~= nil then
						assert(type(key) == "string" and new % 1 == 0 and new >= 0 and new < 2 ^ 63, "not allowed in an ordered store")
						data[key] = new
					end
				end,
				GetSortedAsync = function(_, ascending, size)
					w.reads += 1
					tryFail()
					local list = {}
					for key, value in data do
						table.insert(list, { key = key, value = value })
					end
					table.sort(list, function(a, b)
						return if ascending then a.value < b.value else a.value > b.value
					end)
					return { GetCurrentPage = function() return table.move(list, 1, size, 1, {}) end }
				end,
			}
		end
		function w.board(settings: any?)
			local s: any = { open = w.open, clock = function() return w.now end, nameOf = function(id) return "Player" .. id end }
			for key, value in settings or {} do
				s[key] = value
			end
			return GlobalBoard.new("Coins", s)
		end
		return w
	end

	t.test("many changes are one write, and nothing changed is none", function()
		local w = world()
		local board = w.board()
		for i = 1, 500 do
			board:set(1, i)
		end
		t.expect.equal(w.writes, 0)
		board:flush()
		t.expect.equal(w.writes, 1)
		t.expect.equal(w.stores.Coins["1"], 500)
		board:flush()
		board:set(1, 500)
		board:flush()
		t.expect.equal(w.writes, 1)
	end)

	t.test("a failed write is tried again and isn't lost", function()
		local w = world()
		local board = w.board()
		board:set(1, 10)
		w.fail = 1
		t.expect.equal(select(2, board:flush()), 1)
		t.expect.equal(w.stores.Coins["1"], nil)
		t.expect.equal((board:flush()), 1)
		t.expect.equal(w.stores.Coins["1"], 10)
	end)

	t.test("keeps the best score, also from another server", function()
		local w = world()
		local here, there = w.board(), w.board()
		here:set(1, 100)
		here:flush()
		there:set(1, 40)
		there:flush()
		t.expect.equal(w.stores.Coins["1"], 100)
		local current = w.board({ keepBest = false })
		current:set(1, 40)
		current:flush()
		t.expect.equal(w.stores.Coins["1"], 40)
	end)

	t.test("lists the best first with names, and keeps the list when reading fails", function()
		local w = world()
		local board = w.board({ size = 2 })
		for id, value in { 5, 50, 20 } do
			board:set(id, value)
		end
		board:flush()
		local seen
		board:onUpdate(function(rows) seen = rows end)
		t.expect.truthy(board:refresh())
		t.expect.equal(#seen, 2)
		t.expect.deepEqual(seen[1], { rank = 1, userId = 2, name = "Player2", value = 50 })
		t.expect.equal(seen[2].value, 20)
		w.fail = 1
		t.expect.falsy(board:refresh())
		t.expect.equal(#board.rows, 2)
	end)

	t.test("fastest times: the lowest wins", function()
		local w = world()
		local board = w.board({ lowestWins = true })
		board:set(1, 90)
		board:set(2, 70)
		board:flush()
		board:set(1, 60)
		board:set(2, 80)
		board:flush()
		board:refresh()
		t.expect.equal(board.rows[1].userId, 1)
		t.expect.equal(board.rows[1].value, 60)
		t.expect.equal(board.rows[2].value, 70)
	end)

	t.test("a weekly board starts again on Monday", function()
		local w = world()
		w.now = os.time({ year = 2026, month = 12, day = 13, hour = 23, min = 59, sec = 0 }) -- a Sunday
		local board = w.board({ period = "week" })
		board:set(1, 10)
		board:flush()
		board:refresh()
		t.expect.equal(#board.rows, 1)
		w.now += 120
		board:refresh()
		t.expect.equal(#board.rows, 0)
		board:set(1, 10)
		t.expect.equal((board:flush()), 1)
	end)

	t.test("huge numbers keep their order and about 6 digits", function()
		local last = -1
		for _, value in { 0, 1, 2, 1000, 999_999, 1e6, 5.5e15, 9.99e18, 1e19, 1.00001e19, 1e100, 1e300 } do
			local stored = GlobalBoard.encode(value, true)
			t.expect.truthy(stored > last and stored % 1 == 0 and stored < 2 ^ 53)
			t.expect.truthy(math.abs(GlobalBoard.decode(stored, true) - value) <= value * 1e-6)
			last = stored
		end
	end)

	t.test("test accounts and broken numbers are skipped", function()
		local w = world()
		local board = w.board()
		board:set(-1, 10)
		for _, bad in { 0 / 0, math.huge, -5 } do
			board:set(1, bad)
		end
		board:flush()
		t.expect.equal(w.writes, 0)
		t.expect.throws(function()
			GlobalBoard.new("Coins", { period = "year" })
		end)
	end)
end
