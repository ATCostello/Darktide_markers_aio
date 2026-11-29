local mod = get_mod("markers_aio")

local fs = mod.frame_settings

local RUN_CACHE = false

local FX_DASHED = "dashed"
local FX_ARROWS = "arrows"
local FX_DOTS = "dots"
local FX_SMOKE = "smoke"
local FX_FIRE = "fire"
local FX_ARC = "arc"
local FX_WARP = "warp"
local FX_BEACON = "beacon"
local FX_OFF = "off"

local SOLID_SUBDIVISIONS = 6
local DASH_GAP = 40
local DASH_SUBDIVISIONS = 24
local DOT_RADIUS = 0.45
local DOT_SPACING = 2.5
local ARROW_SPACING = 3
local ARROW_SIZE = 0.8
local ARROW_GAP = 10
local ARROW_SUBDIVISIONS = 4

local PARTICLE_FX = {
	[FX_SMOKE] = {
		path = "content/fx/particles/weapons/grenades/gas_grenade_gas",
		spacing = 3,
		refresh = 8,
		z = 0.2,
	},
	[FX_FIRE] = {
		path = "content/fx/particles/enemies/renegade_flamer/renegade_flamer_fire_lingering",
		spacing = 2.5,
		refresh = 5,
		z = 0.1,
	},
	[FX_ARC] = {
		path = "content/fx/particles/abilities/chainlightning_charge_loop",
		spacing = 4,
		refresh = 6,
		z = 0.6,
	},
	[FX_WARP] = {
		path = "content/fx/particles/abilities/psyker_venting",
		spacing = 3,
		refresh = 6,
		z = 0.3,
	},
	[FX_BEACON] = {
		path = "content/fx/particles/weapons/grenades/shock_mine/shock_mine_idle_01",
		spacing = 5,
		refresh = 6,
		z = 0.3,
	},
}

local ROUTE_Z_OFFSET = 0.5
local PACKAGE_REFERENCE = "markers_aio_spillway_route"
local PACKAGE_LOAD_TIMEOUT = 10
local CACHE_TOLERANCE = 1
local SEED_VERSION = 1
local SEED_MODULE = "markers_aio/scripts/mods/markers_aio/modules/spillway_markers/spillway_route_seed"
local SEED_WRITE_PATH =
	"./../mods/markers_aio/scripts/mods/markers_aio/modules/spillway_markers/spillway_route_seed.lua"
local WAYPOINT_KEY = "spillway_route_waypoints"
local WAYPOINT_VERSION = 1
local state

local function get_world()
	local player = mod.get_local_player()
	local unit = mod.get_player_unit(player)

	if unit and Unit.alive(unit) then
		return Unit.world(unit)
	end
end

local function requires_package(fx)
	return PARTICLE_FX[fx] ~= nil
end

local function package_path_for(fx)
	local config = PARTICLE_FX[fx]

	return config and config.path
end

local function get_route_rgba()
	local pt = fs.per_type and fs.per_type.spillway_path
	local r = math.max(0, math.min(255, pt and pt.colour_R or 161))
	local g = math.max(0, math.min(255, pt and pt.colour_G or 166))
	local b = math.max(0, math.min(255, pt and pt.colour_B or 169))
	local alpha = pt and pt.alpha or 1
	local a = math.max(0, math.min(255, math.floor(alpha * 255)))

	return r, g, b, a
end

local function get_route_color()
	local r, g, b, a = get_route_rgba()

	return Color(a, r, g, b)
end

local function entry_position(entry)
	if entry.position_box then
		return entry.position_box:unbox()
	end

	return entry.position
end

local function destroy_line_object()
	if state and state.line_object and state.world and state.world == get_world() then
		LineObject.reset(state.line_object)
		LineObject.dispatch(state.world, state.line_object)
		World.destroy_line_object(state.world, state.line_object)
	end

	if state then
		state.line_object = nil
	end
end

local function destroy_units()
	if not (state and state.units) then
		return
	end

	local world = state.world

	if not (world and world == get_world()) then
		for i = #state.units, 1, -1 do
			state.units[i] = nil
		end

		return
	end

	for i = #state.units, 1, -1 do
		local unit = state.units[i]

		if unit and Unit.alive(unit) then
			World.destroy_unit(world, unit)
		end

		state.units[i] = nil
	end
end

local function destroy_particles()
	if not (state and state.particle_group) then
		return
	end

	local world = state.world

	if world and world == get_world() then
		World.destroy_particle_group(world, state.particle_group)
	end

	state.particle_group = nil

	if state.particles then
		table.clear(state.particles)
	end
end

local function release_state_package()
	if not (state and state.package_id) then
		return
	end

	local package_manager = Managers.package

	if package_manager and type(package_manager.release) == "function" then
		package_manager:release(state.package_id)
	end

	state.package_id = nil
	state.package_requested = false
	state.package_loaded = false
end

local function destroy_state()
	if state then
		destroy_line_object()
		destroy_units()
		destroy_particles()
		release_state_package()
	end

	state = nil
end

mod.reset_spillway_path_route = function()
	destroy_state()
end

local function get_mission_name()
	local mission = Managers.state.mission

	return mission and mission:mission_name() or "unknown"
end

local function vec_to_table(v)
	return {
		x = v.x,
		y = v.y,
		z = v.z,
	}
end

local function pos_matches(a, b)
	if not (a and b) or not a.x or not b.x then
		return false
	end

	return math.abs(a.x - b.x) <= CACHE_TOLERANCE
		and math.abs(a.y - b.y) <= CACHE_TOLERANCE
		and math.abs(a.z - b.z) <= CACHE_TOLERANCE * 2
end

local _seed_entries

local function seed_entries()
	if _seed_entries == nil then
		local data = mod:io_dofile(SEED_MODULE)
		local entries = {}

		if type(data) == "table" and type(data.entries) == "table" then
			for i = 1, #data.entries do
				entries[#entries + 1] = data.entries[i]
			end
		end

		if #entries > 0 then
			mod:info("[spillway_route] loaded %d route(s) from the seed file", #entries)
		end

		_seed_entries = entries
	end

	return _seed_entries
end

local function find_route_entry(from_table, to_table)
	local entries = seed_entries()

	for i = 1, #entries do
		local entry = entries[i]

		if entry and pos_matches(entry.from, from_table) and pos_matches(entry.to, to_table) then
			return entry
		end
	end

	return nil
end

local function waypoint_entries()
	local data = mod:get(WAYPOINT_KEY)

	if type(data) ~= "table" or data.version ~= WAYPOINT_VERSION then
		return {}
	end

	return type(data.entries) == "table" and data.entries or {}
end

local function find_waypoint_entry(entries, from_table, to_table)
	for i = 1, #entries do
		local entry = entries[i]

		if entry and pos_matches(entry.from, from_table) and pos_matches(entry.to, to_table) then
			return entry, i
		end
	end

	return nil
end

local function save_waypoint_entries(entries)
	mod:set(WAYPOINT_KEY, {
		version = WAYPOINT_VERSION,
		entries = entries,
	})
end

local function leg_waypoints(from_table, to_table)
	local session = find_waypoint_entry(waypoint_entries(), from_table, to_table)

	if session and type(session.points) == "table" and #session.points > 0 then
		return session.points
	end

	local route_entry = find_route_entry(from_table, to_table)

	if route_entry and type(route_entry.waypoints) == "table" and #route_entry.waypoints > 0 then
		return route_entry.waypoints
	end

	return nil
end

local function format_vec(v)
	return string.format("{ x = %.3f, y = %.3f, z = %.3f }", v.x, v.y, v.z)
end

local function format_points(points)
	local parts = {}

	for i = 1, #points do
		parts[#parts + 1] = format_vec(points[i])
	end

	return "{ " .. table.concat(parts, ", ") .. " }"
end

local function build_seed_source(entries, version)
	local lines = {
		"return {",
		"\tversion = " .. (version or SEED_VERSION) .. ",",
		"\tentries = {",
	}

	for i = 1, #entries do
		local entry = entries[i]

		lines[#lines + 1] = "\t\t{"
		lines[#lines + 1] = "\t\t\tmission = " .. string.format("%q", entry.mission or "unknown") .. ","

		local label = entry.label or entry.path_label
		if not label then
			if entry.crossroad_id and entry.road_id then
				label = tostring(entry.crossroad_id) .. ":" .. tostring(entry.road_id)
			elseif entry.from_order and entry.to_order then
				label = tostring(entry.from_order) .. "->" .. tostring(entry.to_order)
			end
		end
		if label then
			lines[#lines + 1] = "\t\t\tlabel = " .. string.format("%q", label) .. ","
		end

		if entry.crossroad_id then
			lines[#lines + 1] = "\t\t\tcrossroad_id = " .. string.format("%q", entry.crossroad_id) .. ","
		end
		if entry.road_id ~= nil then
			lines[#lines + 1] = "\t\t\troad_id = " .. entry.road_id .. ","
		end
		if entry.from_order ~= nil then
			lines[#lines + 1] = "\t\t\tfrom_order = " .. entry.from_order .. ","
		end
		if entry.to_order ~= nil then
			lines[#lines + 1] = "\t\t\tto_order = " .. entry.to_order .. ","
		end

		lines[#lines + 1] = "\t\t\tfrom = " .. format_vec(entry.from) .. ","
		lines[#lines + 1] = "\t\t\tto = " .. format_vec(entry.to) .. ","

		if type(entry.points) == "table" and #entry.points > 0 then
			lines[#lines + 1] = "\t\t\tpoints = " .. format_points(entry.points) .. ","
		end

		if type(entry.waypoints) == "table" and #entry.waypoints > 0 then
			lines[#lines + 1] = "\t\t\twaypoints = " .. format_points(entry.waypoints) .. ","
		end

		lines[#lines + 1] = "\t\t},"
	end

	lines[#lines + 1] = "\t},"
	lines[#lines + 1] = "}"
	lines[#lines + 1] = ""

	return table.concat(lines, "\n")
end

mod.clear_spillway_route_cache = function()
	if not RUN_CACHE then
		return
	end

	local session_count = #waypoint_entries()
	local seeded_count = #seed_entries()

	save_waypoint_entries({})

	_seed_entries = {}

	local file = Mods.lua.io.open(SEED_WRITE_PATH, "w")
	local file_ok = false

	if file then
		file:write(build_seed_source({}))
		file:close()
		file_ok = true
	end

	mod.reset_spillway_path_route()

	mod:info(
		"[spillway_route] cleared %d session waypoint group(s) and %d seeded route(s)",
		session_count,
		seeded_count
	)

	if file_ok then
		mod:echo(
			string.format("Cleared %d session waypoint group(s) and %d seeded route(s).", session_count, seeded_count)
		)
	else
		mod:echo(
			string.format(
				"Cleared %d session waypoint group(s). Seed file reset failed (in-memory only).",
				session_count
			)
		)
	end
end

if RUN_CACHE then
	mod:command(
		"spillway_route_clear",
		"Clear session waypoints and reset the Spillway route seed file to empty",
		function()
			mod.clear_spillway_route_cache()
		end
	)
end

local function get_player_position()
	local player = mod.get_local_player()
	local unit = mod.get_player_unit(player)

	if not (unit and Unit.alive(unit)) then
		return nil
	end

	local position = Unit.local_position(unit, 1)

	if not position then
		return nil
	end

	return Vector3(position.x, position.y, position.z)
end

mod:command("pos_dump", "Copy your current position to the clipboard in seed-table format", function()
	local point = get_player_position()

	if not point then
		mod:echo("Player position is not available.")

		return
	end

	local text = format_vec(point)

	mod:info("[spillway_route] pos_dump %s", text)
	mod:echo(text)
	Clipboard.put(text)
end)

local function distance_to_segment(point, a, b)
	local ab = b - a
	local ab_len_sq = Vector3.dot(ab, ab)

	if ab_len_sq <= 0.0001 then
		return Vector3.distance(point, a)
	end

	local t = Vector3.dot(point - a, ab) / ab_len_sq

	t = math.max(0, math.min(1, t))

	return Vector3.distance(point, a + ab * t)
end

local function select_leg(legs, point, arg1, arg2)
	local first = tonumber(arg1)
	local second = tonumber(arg2)

	local function leg_distance(leg)
		return distance_to_segment(point, entry_position(leg.from), entry_position(leg.to))
	end

	if first and second then
		for i = 1, #legs do
			local candidate = legs[i]

			if
				candidate
				and candidate.from
				and candidate.to
				and tonumber(candidate.from_order) == first
				and tonumber(candidate.to_order) == second
			then
				return candidate, i, leg_distance(candidate)
			end
		end
	end

	local leg = first and legs[first]

	if leg and leg.from and leg.to then
		return leg, first, leg_distance(leg)
	end

	local best, best_dist, best_index

	for i = 1, #legs do
		local candidate = legs[i]

		if candidate and candidate.from and candidate.to then
			local dist = leg_distance(candidate)

			if not best_dist or dist < best_dist then
				best, best_dist, best_index = candidate, dist, i
			end
		end
	end

	return best, best_index, best_dist
end

local function describe_leg(leg, leg_index)
	return string.format(
		"leg %s (marker %s -> %s)",
		tostring(leg_index),
		tostring(leg.from_order),
		tostring(leg.to_order)
	)
end

if RUN_CACHE then
	mod:command(
		"spillway_route_waypoint",
		"Pin a waypoint at your current position onto the nearest Spillway route leg (optional: leg index, or from/to marker orders)",
		function(arg1, arg2)
			local legs = mod.get_spillway_route_legs()

			if not legs or #legs == 0 then
				mod:echo("No Spillway route legs available right now.")

				return
			end

			local point = get_player_position()

			if not point then
				mod:echo("Player position is not available.")

				return
			end

			local leg, leg_index, dist = select_leg(legs, point, arg1, arg2)

			if not leg then
				mod:echo("Could not find a route leg to attach the waypoint to.")

				return
			end

			local from_key = vec_to_table(entry_position(leg.from))
			local to_key = vec_to_table(entry_position(leg.to))
			local entries = waypoint_entries()
			local entry = find_waypoint_entry(entries, from_key, to_key)

			if not entry then
				entry = {
					mission = get_mission_name(),
					from = from_key,
					to = to_key,
					points = {},
				}

				local route_entry = find_route_entry(from_key, to_key)

				if route_entry and type(route_entry.waypoints) == "table" then
					for i = 1, #route_entry.waypoints do
						entry.points[#entry.points + 1] = route_entry.waypoints[i]
					end
				end

				entries[#entries + 1] = entry
			end

			if type(entry.points) ~= "table" then
				entry.points = {}
			end

			entry.points[#entry.points + 1] = vec_to_table(point)
			save_waypoint_entries(entries)

			mod.reset_spillway_path_route()

			mod:info(
				"[spillway_route] waypoint #%d pinned to %s at (%.3f, %.3f, %.3f), %.1fm off the leg line",
				#entry.points,
				describe_leg(leg, leg_index),
				point.x,
				point.y,
				point.z,
				dist or 0
			)
			mod:echo(
				string.format(
					"Waypoint #%d pinned to %s, %.1fm off the line.",
					#entry.points,
					describe_leg(leg, leg_index),
					dist or 0
				)
			)
		end
	)

	mod:command(
		"spillway_route_waypoint_undo",
		"Remove the last pinned waypoint from the nearest Spillway route leg (optional: leg index, or from/to marker orders)",
		function(arg1, arg2)
			local legs = mod.get_spillway_route_legs()

			if not legs or #legs == 0 then
				mod:echo("No Spillway route legs available right now.")

				return
			end

			local point = get_player_position() or entry_position(legs[1].from)
			local leg, leg_index = select_leg(legs, point, arg1, arg2)

			if not leg then
				mod:echo("Could not find a route leg.")

				return
			end

			local from_key = vec_to_table(entry_position(leg.from))
			local to_key = vec_to_table(entry_position(leg.to))
			local entries = waypoint_entries()
			local entry, entry_index = find_waypoint_entry(entries, from_key, to_key)

			if not (entry and type(entry.points) == "table" and #entry.points > 0) then
				if leg_waypoints(from_key, to_key) then
					mod:echo("That leg's waypoints come from the seed file, not from this session.")
				else
					mod:echo("No saved waypoints on that leg.")
				end

				return
			end

			table.remove(entry.points)

			local remaining = #entry.points

			if remaining == 0 then
				table.remove(entries, entry_index)
			end

			save_waypoint_entries(entries)

			mod.reset_spillway_path_route()

			mod:echo(
				string.format(
					"Removed last waypoint from %s. %d waypoint(s) remain.",
					describe_leg(leg, leg_index),
					remaining
				)
			)
		end
	)

	mod:command(
		"spillway_route_waypoints_clear",
		"Remove every waypoint pinned this session (seed-file waypoints are kept)",
		function()
			local count = #waypoint_entries()

			save_waypoint_entries({})

			mod.reset_spillway_path_route()

			mod:echo(string.format("Cleared %d saved waypoint group(s). Seed-file waypoints are untouched.", count))
		end
	)

	mod:command("spillway_route_waypoints_list", "List every saved Spillway waypoint group", function()
		local entries = waypoint_entries()

		if #entries == 0 then
			mod:echo("No saved waypoint groups.")

			return
		end

		for i = 1, #entries do
			local entry = entries[i]
			local points = type(entry.points) == "table" and #entry.points or 0

			mod:echo(
				string.format(
					"[%d] %s: %s -> %s (%d waypoint(s))",
					i,
					tostring(entry.mission),
					format_vec(entry.from),
					format_vec(entry.to),
					points
				)
			)
		end
	end)

	mod:command(
		"spillway_route_legs_list",
		"List the current Spillway route legs with their index, marker orders and pinned waypoint count",
		function()
			local legs = mod.get_spillway_route_legs()

			if not legs or #legs == 0 then
				mod:echo("No Spillway route legs available right now.")

				return
			end

			for i = 1, #legs do
				local leg = legs[i]
				local count = 0

				if leg and leg.from and leg.to then
					local waypoints =
						leg_waypoints(vec_to_table(entry_position(leg.from)), vec_to_table(entry_position(leg.to)))

					count = waypoints and #waypoints or 0
				end

				mod:echo(
					string.format(
						"leg %d: marker %s -> %s (%d waypoint(s))",
						i,
						tostring(leg and leg.from_order),
						tostring(leg and leg.to_order),
						count
					)
				)
			end
		end
	)
end

mod.save_spillway_route = function(leg)
	if not leg or not (leg.from and leg.to) then
		return false, "Could not find a route leg to save."
	end

	local from_key = vec_to_table(entry_position(leg.from))
	local to_key = vec_to_table(entry_position(leg.to))
	local session = find_waypoint_entry(waypoint_entries(), from_key, to_key)
	local route_entry = find_route_entry(from_key, to_key)
	local waypoints

	if session and type(session.points) == "table" and #session.points > 0 then
		waypoints = session.points
	elseif route_entry and type(route_entry.waypoints) == "table" and #route_entry.waypoints > 0 then
		waypoints = route_entry.waypoints
	end

	if not waypoints or #waypoints == 0 then
		return false, "That route has no waypoints to save. Pin waypoints first."
	end

	local entries = seed_entries()
	local target

	for i = 1, #entries do
		if entries[i] and pos_matches(entries[i].from, from_key) and pos_matches(entries[i].to, to_key) then
			target = entries[i]

			break
		end
	end

	if not target then
		target = {
			mission = get_mission_name(),
			from = from_key,
			to = to_key,
		}

		entries[#entries + 1] = target
	end

	target.waypoints = {}

	for i = 1, #waypoints do
		target.waypoints[i] = {
			x = waypoints[i].x,
			y = waypoints[i].y,
			z = waypoints[i].z,
		}
	end

	target.from_order = target.from_order or leg.from_order
	target.to_order = target.to_order or leg.to_order
	target.crossroad_id = target.crossroad_id or leg.crossroad_id
	target.road_id = target.road_id or leg.road_id

	if not target.label then
		if target.crossroad_id and target.road_id then
			target.label = tostring(target.crossroad_id) .. tostring(target.road_id)
		elseif target.from_order and target.to_order then
			target.label = tostring(target.from_order) .. "->" .. tostring(target.to_order)
		end
	end

	if type(target.points) ~= "table" then
		target.points = {}
	end

	local source = build_seed_source(entries)
	local file = Mods.lua.io.open(SEED_WRITE_PATH, "w")

	if not file then
		local err = "could not open " .. SEED_WRITE_PATH

		mod:info("[spillway_route] route save failed (%s); dumping source below", err)
		mod:echo("Could not write the seed file; dumping route source to the log instead.")

		for line in string.gmatch(source, "[^\n]+") do
			mod:info("[spillway_route][seed] %s", line)
		end

		return false, err
	end

	file:write(source)
	file:close()

	_seed_entries = nil

	return true, target.label, #waypoints, #entries
end

if RUN_CACHE then
	mod:command(
		"spillway_route_save",
		"Save one Spillway route (its waypoints) into the seed file, replacing only that route: spillway_route_save [leg index | from to]",
		function(arg1, arg2)
			local legs = mod.get_spillway_route_legs()

			if not legs or #legs == 0 then
				mod:echo("No Spillway route legs available right now.")

				return
			end

			local point = get_player_position() or entry_position(legs[1].from)
			local leg, leg_index = select_leg(legs, point, arg1, arg2)

			if not leg then
				mod:echo("Could not find a route leg to save.")

				return
			end

			local ok, label, waypoint_count, total = mod.save_spillway_route(leg)

			if not ok then
				mod:echo(label or "Route save failed.")

				return
			end

			mod.reset_spillway_path_route()

			mod:info(
				"[spillway_route] saved route %s (%d waypoint(s)) to the seed file, %d route(s) total",
				tostring(label),
				waypoint_count or 0,
				total or 0
			)
			mod:echo(
				string.format(
					"Saved route %s with %d waypoint(s) (%d route(s) in seed).",
					tostring(label),
					waypoint_count or 0,
					total or 0
				)
			)
		end
	)
end

local function leg_anchor_positions(leg)
	local from_pos = vec_to_table(entry_position(leg.from))
	local to_pos = vec_to_table(entry_position(leg.to))
	local anchors = { from_pos }
	local waypoints = leg_waypoints(from_pos, to_pos)
	local waypoint_count = 0

	if waypoints then
		for i = 1, #waypoints do
			local point = waypoints[i]

			if point and point.x then
				waypoint_count = waypoint_count + 1

				anchors[#anchors + 1] = {
					x = point.x,
					y = point.y,
					z = point.z,
				}
			end
		end
	end

	anchors[#anchors + 1] = to_pos

	if waypoint_count > 0 then
		local leg_label = leg.path_label
			or (leg.crossroad_id and leg.road_id and (tostring(leg.crossroad_id) .. ":" .. tostring(leg.road_id)))
			or string.format("marker %s -> %s", tostring(leg.from_order), tostring(leg.to_order))
		local from_str_pos = leg.from and entry_position(leg.from)
		local to_str_pos = leg.to and entry_position(leg.to)
		local from_str = from_str_pos
				and string.format("(%.3f,%.3f,%.3f)", from_str_pos.x, from_str_pos.y, from_str_pos.z)
			or "?"
		local to_str = to_str_pos and string.format("(%.3f,%.3f,%.3f)", to_str_pos.x, to_str_pos.y, to_str_pos.z) or "?"

		mod:info(
			"[spillway_route] leg %d (%s) %s -> %s using %d mapped waypoint(s)",
			state.route_index,
			leg_label,
			from_str,
			to_str,
			waypoint_count
		)
		if RUN_CACHE then
			mod:echo(
				string.format(
					"[spillway_route] leg %d using %d waypoint(s): %s",
					state.route_index,
					waypoint_count,
					leg_label
				)
			)
		end
	else
		local leg_label = leg.path_label
			or (leg.crossroad_id and leg.road_id and (tostring(leg.crossroad_id) .. ":" .. tostring(leg.road_id)))
			or string.format("marker %s -> %s", tostring(leg.from_order), tostring(leg.to_order))
		if RUN_CACHE then
			mod:echo(
				string.format(
					"[spillway_route] leg %d using direct line (no waypoints): %s",
					state.route_index,
					leg_label
				)
			)
		end
	end

	return anchors
end

local function update_build_stage(legs)
	if state.route_index > #legs then
		state.stage = requires_package(state.fx) and "package" or "render"

		return
	end

	local leg = legs[state.route_index]

	if not (leg and leg.from and leg.to) then
		mod:info(
			"[spillway_route] skipping leg %d (from=%s, to=%s, legs=%d)",
			state.route_index,
			tostring(leg and leg.from ~= nil),
			tostring(leg and leg.to ~= nil),
			#legs
		)

		state.route_points[state.route_index] = {}
		state.route_index = state.route_index + 1

		return
	end

	local anchors = leg_anchor_positions(leg)
	local boxes = {}

	for i = 1, #anchors do
		local anchor = anchors[i]

		boxes[#boxes + 1] = Vector3Box(Vector3(anchor.x, anchor.y, anchor.z))
	end

	state.route_points[state.route_index] = boxes
	state.route_index = state.route_index + 1
end

local function update_package_stage(dt)
	local package_path = package_path_for(state.fx)

	if not package_path then
		state.stage = "render"

		return
	end

	if state.package_loaded then
		state.stage = "render"

		return
	end

	if state.package_requested then
		state.package_wait = (state.package_wait or 0) + (dt or 0)

		if state.package_wait >= PACKAGE_LOAD_TIMEOUT then
			mod:info("[spillway_route] timed out loading package '%s'", package_path)

			state.package_failed = true
		end
	end

	if state.package_failed then
		mod:info("[spillway_route] falling back to '%s' (package unavailable)", FX_DASHED)

		state.fx = FX_DASHED
		state.stage = "render"

		return
	end

	if state.package_requested then
		return
	end

	local package_manager = Managers.package

	if not (package_manager and type(package_manager.load) == "function" and type(package_manager.has_loaded) == "function") then
		state.package_failed = true

		return
	end

	if package_manager:has_loaded(package_path) and not state.package_id then
		state.package_loaded = true
		state.stage = "render"

		return
	end

	if not Application.can_get_resource("package", package_path) then
		state.package_failed = true

		mod:info("[spillway_route] '%s' is not available as a package", package_path)

		return
	end

	state.package_requested = true

	mod:info("[spillway_route] loading package '%s'", package_path)

	state.package_id = package_manager:load(package_path, PACKAGE_REFERENCE, function()
		if state and state.package_id then
			state.package_loaded = true
		end
	end)

	if not state.package_id then
		state.package_requested = false
		state.package_failed = true
	end
end

local function walk_points(points, spacing, callback)
	local count = #points

	if count < 2 then
		if count == 1 then
			callback(points[1]:unbox())
		end

		return
	end

	local prev = points[1]:unbox()

	callback(prev)

	for i = 2, count do
		local cur = points[i]:unbox()
		local diff = cur - prev
		local distance = Vector3.length(diff)

		if distance > 0.01 then
			local direction = diff / distance
			local travelled = spacing

			while travelled < distance do
				callback(prev + direction * travelled)

				travelled = travelled + spacing
			end
		end

		prev = cur
	end
end

local function ensure_line_object()
	local world = state.world

	if not world then
		return
	end

	if state.line_object and state.line_object_world ~= world then
		state.line_object = nil
	end

	if state.line_object then
		return
	end

	local line_object = World.create_line_object(world)

	if line_object then
		state.line_object = line_object
		state.line_object_world = world
	end
end

local function draw_line_route()
	ensure_line_object()

	local world = state.world
	local line_object = state.line_object

	if not (world and line_object) then
		return
	end

	local dashed = state.fx == FX_DASHED
	local color = get_route_color()

	LineObject.reset(line_object)

	for r = 1, #state.route_points do
		local points = state.route_points[r]

		if points then
			for i = 1, #points - 1 do
				local a = points[i]:unbox() + Vector3(0, 0, ROUTE_Z_OFFSET)
				local b = points[i + 1]:unbox() + Vector3(0, 0, ROUTE_Z_OFFSET)

				if dashed then
					LineObject.add_segmented_line(line_object, color, a, b, DASH_GAP, DASH_SUBDIVISIONS)
				else
					LineObject.add_segmented_line(line_object, color, a, b, 0, SOLID_SUBDIVISIONS)
				end
			end
		end
	end

	LineObject.dispatch(world, line_object)
end

local function add_dot_position(position)
	local line_object = state.line_object

	if line_object then
		LineObject.add_circle(
			line_object,
			state.draw_color,
			position + Vector3(0, 0, ROUTE_Z_OFFSET),
			DOT_RADIUS,
			state.draw_up,
			16
		)
	end
end

local function draw_dot_route()
	ensure_line_object()

	local world = state.world
	local line_object = state.line_object

	if not (world and line_object) then
		return
	end

	state.draw_color = get_route_color()
	state.draw_up = Vector3.up()

	LineObject.reset(line_object)

	for r = 1, #state.route_points do
		local points = state.route_points[r]

		if points then
			walk_points(points, DOT_SPACING, add_dot_position)
		end
	end

	LineObject.dispatch(world, line_object)
end

local function draw_arrow_route()
	ensure_line_object()

	local world = state.world
	local line_object = state.line_object

	if not (world and line_object) then
		return
	end

	local color = get_route_color()
	local up = Vector3.up()

	LineObject.reset(line_object)

	for r = 1, #state.route_points do
		local points = state.route_points[r]

		if points then
			for i = 1, #points - 1 do
				local a = points[i]:unbox()
				local b = points[i + 1]:unbox()
				local diff = b - a
				local distance = Vector3.length(diff)

				if distance > 0.01 then
					local direction = diff / distance
					local perpendicular = Vector3.normalize(Vector3.cross(direction, up))
					local half = ARROW_SIZE * 0.5
					local travelled = ARROW_SPACING * 0.5

					while travelled < distance do
						local center = a + direction * travelled + Vector3(0, 0, ROUTE_Z_OFFSET)
						local tip = center + direction * half
						local back_left = center - direction * half + perpendicular * half
						local back_right = center - direction * half - perpendicular * half

						LineObject.add_segmented_line(line_object, color, back_left, tip, ARROW_GAP, ARROW_SUBDIVISIONS)
						LineObject.add_segmented_line(
							line_object,
							color,
							back_right,
							tip,
							ARROW_GAP,
							ARROW_SUBDIVISIONS
						)

						travelled = travelled + ARROW_SPACING
					end
				end
			end
		end
	end

	LineObject.dispatch(world, line_object)
end

local function ensure_particle_group(world)
	if state.particle_group then
		return state.particle_group
	end

	local group = World.create_particle_group(world)

	if group then
		state.particle_group = group
	end

	return state.particle_group
end

local function spawn_particle_at_position(position)
	local config = state.particle_config
	local group = state.particle_group

	if not (config and group and state.world) then
		return
	end

	local id = World.create_particles(state.world, config.path, position + Vector3(0, 0, config.z), nil, nil, group)

	if id then
		state.particle_spawned = state.particle_spawned + 1
	end
end

local function spawn_particle_route()
	local config = PARTICLE_FX[state.fx]
	local world = state.world

	if not (config and world) then
		return
	end

	destroy_particles()

	local group = ensure_particle_group(world)

	if not group then
		mod:info("[spillway_route] could not create a particle group for '%s'", state.fx)

		return
	end

	state.particle_config = config
	state.particle_spawned = 0

	for r = 1, #state.route_points do
		local points = state.route_points[r]

		if points then
			walk_points(points, config.spacing, spawn_particle_at_position)
		end
	end

	state.particle_timer = 0

	if state.particle_spawned > 0 then
		mod:info("[spillway_route] spawned %d '%s' effects", state.particle_spawned, state.fx)

		state.stage = "done"

		return
	end

	state.particle_wait = (state.particle_wait or 0) + 1

	if state.particle_wait >= 5 then
		mod:info("[spillway_route] '%s' effects unavailable, falling back to '%s'", state.fx, FX_DASHED)

		state.fx = FX_DASHED
		state.stage = "render"
	end
end

local function update_render_stage(dt)
	state.world = state.world or get_world()

	if not state.world then
		return
	end

	local fx = state.fx

	if fx == FX_DASHED then
		draw_line_route()
	elseif fx == FX_ARROWS then
		draw_arrow_route()
	elseif fx == FX_DOTS then
		draw_dot_route()
	elseif PARTICLE_FX[fx] then
		spawn_particle_route()
	else
		state.stage = "done"
	end
end

local function update_done_stage(dt)
	local config = PARTICLE_FX[state.fx]

	if config then
		state.particle_timer = (state.particle_timer or 0) + (dt or 0)

		if state.particle_timer >= config.refresh then
			state.particle_timer = 0

			spawn_particle_route()
		end
	end
end

local function normalize_fx(fx)
	if
		fx == FX_DASHED
		or fx == FX_ARROWS
		or fx == FX_DOTS
		or fx == FX_SMOKE
		or fx == FX_FIRE
		or fx == FX_ARC
		or fx == FX_WARP
		or fx == FX_BEACON
		or fx == FX_OFF
	then
		return fx
	end

	return FX_DASHED
end

local function start_state(legs, fx)
	state = {
		world = get_world(),
		legs = legs,
		route_index = 1,
		route_points = {},
		units = {},
		particles = {},
		particle_group = nil,
		particle_timer = 0,
		particle_wait = 0,
		stage = "build",
		requested_fx = fx,
		fx = fx,
		line_object = nil,
		line_object_world = nil,
		package_requested = false,
		package_wait = 0,
		package_loaded = false,
		package_failed = false,
		package_id = nil,
	}
end

mod.update_spillway_path_route = function(dt)
	if not fs.mod_enabled then
		return
	end

	mod.ensure_spillway_mission()

	local enable = fs.enable
	local fx = normalize_fx(fs.spillway_route_fx)

	if not (enable and enable.spillway_path and enable.spillway_path_route) then
		if state then
			mod.reset_spillway_path_route()
		end

		return
	end

	if fx == FX_OFF then
		if state then
			mod.reset_spillway_path_route()
		end

		return
	end

	if state and state.requested_fx ~= fx then
		mod.reset_spillway_path_route()
	end

	if not state then
		local legs = mod.get_spillway_route_legs()

		if not legs or #legs == 0 then
			return
		end

		local leg_summaries = {}
		for i = 1, math.min(#legs, 5) do
			local leg = legs[i]
			local lbl = leg
				and (
					leg.path_label
					or (leg.crossroad_id and leg.road_id and (tostring(leg.crossroad_id) .. ":" .. tostring(leg.road_id)))
					or string.format("%s->%s", tostring(leg.from_order), tostring(leg.to_order))
				)
			if lbl then
				leg_summaries[#leg_summaries + 1] = lbl
			end
		end
		local summary = #leg_summaries > 0 and table.concat(leg_summaries, ", ") or "n/a"

		start_state(legs, fx)
	end

	state.world = state.world or get_world()

	if state.stage == "build" then
		update_build_stage(state.legs)
	elseif state.stage == "package" then
		update_package_stage(dt)
	elseif state.stage == "render" then
		update_render_stage(dt)
	elseif state.stage == "done" then
		update_done_stage(dt)
	end
end
