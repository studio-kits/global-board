--!strict
-- A global leaderboard that stays inside Roblox's data store limits.
-- Scores are kept in memory and sent now and then, only if they changed. The list is read once per server, not per player.
--
--	local board = GlobalBoard.new("Coins")
--	board:set(player.UserId, 1250)
--	board:onUpdate(function(rows) end)     rows = { { rank, userId, name, value }, ... }
--	board:run()

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")

export type Row = { rank: number, userId: number, name: string, value: number }
export type Settings = {
	size: number?,
	readEvery: number?,
	writeEvery: number?,
	period: string?,
	big: boolean?,
	lowestWins: boolean?,
	keepBest: boolean?,
	-- For tests.
	open: ((name: string) -> any)?,
	clock: (() -> number)?,
	nameOf: ((userId: number) -> string)?,
}

local DEFAULTS = { size = 50, readEvery = 60, writeEvery = 60, period = "ever", keepBest = true }
-- Ordered data stores only hold whole numbers up to about 9e18. "big" stores the logarithm instead, which is good
-- for about 6 digits and goes on forever.
local LOG_STEP = math.log(1.0000001)

local GlobalBoard = {}
GlobalBoard.__index = GlobalBoard

function GlobalBoard.encode(value: number, big: boolean?): number
	if not big then
		return math.floor(value)
	elseif value < 1 then
		return 0
	end
	return math.floor(math.log(value) / LOG_STEP) + 1
end

function GlobalBoard.decode(stored: number, big: boolean?): number
	if not big then
		return stored
	elseif stored <= 0 then
		return 0
	end
	return math.exp((stored - 1) * LOG_STEP)
end

function GlobalBoard.new(name: string, settings: Settings?)
	local s: any = table.clone(DEFAULTS)
	for key, value in (settings or {}) :: any do
		s[key] = value
	end
	if not table.find({ "ever", "day", "week", "month" }, s.period) then
		error("period must be ever, day, week or month", 2)
	end
	return setmetatable({
		name = name,
		settings = s,
		rows = {} :: { Row },
		_waiting = {} :: { [number]: number },
		_sent = {} :: { [number]: number },
		_names = {} :: { [number]: string },
		_stores = {} :: { [string]: any },
		_listeners = {} :: { (rows: { Row }) -> () },
		_clock = s.clock or os.time,
	}, GlobalBoard) :: any
end

-- A new period is a new store, so a weekly board empties itself. Weeks start on Monday, all times are UTC.
function GlobalBoard._storeName(self: any): string
	local period, now = self.settings.period, self._clock()
	if period == "day" then
		return self.name .. "_day" .. now // 86400
	elseif period == "week" then
		return self.name .. "_week" .. (now // 86400 + 3) // 7
	elseif period == "month" then
		local date = os.date("!*t", now) :: any
		return string.format("%s_month%d-%02d", self.name, date.year, date.month)
	end
	return self.name
end

function GlobalBoard._store(self: any): any
	local name = self:_storeName()
	if self._storeNow ~= name then
		self._storeNow = name
		self._sent = {}
	end
	if not self._stores[name] then
		local open = self.settings.open or function(n)
			return DataStoreService:GetOrderedDataStore(n)
		end
		self._stores = { [name] = open(name) }
	end
	return self._stores[name]
end

-- Remembers a score. It is sent later, so you can call this as often as you like.
function GlobalBoard.set(self: any, userId: number, value: number)
	-- Test accounts in Studio have negative ids, and those can't be stored.
	if userId <= 0 or value ~= value or value < 0 or value == math.huge then
		return
	end
	self._waiting[userId] = value
end

-- Sends the scores that changed. Returns how many were sent and how many failed. Failed ones are tried next time.
function GlobalBoard.flush(self: any, only: number?): (number, number)
	local s, sent, failed = self.settings, 0, 0
	local ok, store = pcall(self._store, self)
	if not ok then
		return 0, 0
	end
	local batch = {}
	for userId, value in self._waiting do
		if not only or only == userId then
			batch[userId] = value
		end
	end
	for userId, value in batch do
		local stored = GlobalBoard.encode(value, s.big)
		if self._sent[userId] ~= stored then
			local good = pcall(function()
				store:UpdateAsync(tostring(userId), function(old)
					if old and s.keepBest and (if s.lowestWins then old <= stored else old >= stored) then
						return nil
					end
					return stored
				end)
			end)
			if good then
				sent += 1
				self._sent[userId] = stored
			else
				failed += 1
				continue
			end
		end
		-- It may have changed while we were waiting for the data store.
		if self._waiting[userId] == value then
			self._waiting[userId] = nil
		end
	end
	return sent, failed
end

function GlobalBoard._nameOf(self: any, userId: number): string
	local known = self._names[userId]
	if known then
		return known
	end
	local player = Players:GetPlayerByUserId(userId)
	local ok, name = true, player and player.Name
	if not name then
		ok, name = pcall(self.settings.nameOf or function(id)
			return Players:GetNameFromUserIdAsync(id)
		end, userId)
	end
	if ok and name then
		self._names[userId] = name
		return name
	end
	return "[unknown]"
end

-- Reads the top of the list. If that fails, the old list stays up.
function GlobalBoard.refresh(self: any): boolean
	local s = self.settings
	local ok, page = pcall(function()
		return self:_store():GetSortedAsync(s.lowestWins == true, math.clamp(s.size, 1, 100)):GetCurrentPage()
	end)
	if not ok then
		return false
	end
	local rows: { Row } = {}
	for rank, entry in page do
		local userId = tonumber(entry.key) or 0
		rows[rank] = { rank = rank, userId = userId, name = self:_nameOf(userId), value = GlobalBoard.decode(entry.value, s.big) }
	end
	self.rows = rows
	for _, listener in self._listeners do
		task.spawn(listener, rows)
	end
	return true
end

function GlobalBoard.onUpdate(self: any, listener: (rows: { Row }) -> ())
	table.insert(self._listeners, listener)
	if #self.rows > 0 then
		task.spawn(listener, self.rows)
	end
end

-- Keeps sending and reading in the background, and sends a player's score when they leave.
function GlobalBoard.run(self: any)
	if self._running then
		return
	end
	self._running = true
	local s = self.settings
	task.spawn(function()
		while self._running do
			self:refresh()
			-- A random part, so that all your servers don't ask at the same moment.
			task.wait(s.readEvery * (0.9 + 0.2 * math.random()))
		end
	end)
	task.spawn(function()
		while self._running do
			task.wait(s.writeEvery * (0.9 + 0.2 * math.random()))
			self:flush()
		end
	end)
	self._leaving = Players.PlayerRemoving:Connect(function(player)
		self:flush(player.UserId)
	end)
	game:BindToClose(function()
		self:flush()
	end)
end

function GlobalBoard.stop(self: any)
	self._running = false
	if self._leaving then
		self._leaving:Disconnect()
	end
end

return GlobalBoard
