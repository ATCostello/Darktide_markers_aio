local mod = get_mod("markers_aio")
local MarkerTemplate = mod:io_dofile("markers_aio/scripts/mods/markers_aio/modules/ammo_med/ammo_med_markers_template")

local HudElementWorldMarkers = require("scripts/ui/hud/elements/world_markers/hud_element_world_markers")
local Pickups = require("scripts/settings/pickup/pickups")
local HUDElementInteractionSettings = require("scripts/ui/hud/elements/interaction/hud_element_interaction_settings")
local WorldMarkerTemplateInteraction =
	require("scripts/ui/hud/elements/world_markers/templates/world_marker_template_interaction")
local UIWidget = require("scripts/managers/ui/ui_widget")
local UIFontSettings = require("scripts/managers/ui/ui_font_settings")
local UISettings = require("scripts/settings/ui/ui_settings")

local fs = mod.frame_settings

local AmmoUtility = require("scripts/utilities/ammo")
local BuffSettings = require("scripts/settings/buff/buff_settings")
local PlayerUnitStatus = require("scripts/utilities/attack/player_unit_status")
local medical_crate_config = require("scripts/settings/deployables/templates/medical_crate")

local STATIC_WEAPON_SLOTS = {
	"slot_primary",
	"slot_secondary",
}

local AMMO_STATUS_CIRCLE_SIZE = {
	30,
	30,
}

local DEFAULT_BACKGROUND_SIZE = {
	128,
	128,
}

local temp_numeric_parts = {}

local FIELD_IMPROV_ICON = "content/ui/materials/hud/interactions/icons/cosmetics_store"

mod.ammo_status_colour_markup = function(text, kind)
	local ammo_fs = mod.frame_settings
	local r, g, b

	if kind == "waste" then
		r = ammo_fs and ammo_fs.ammo_status_waste_colour_R
		g = ammo_fs and ammo_fs.ammo_status_waste_colour_G
		b = ammo_fs and ammo_fs.ammo_status_waste_colour_B
	else
		r = ammo_fs and ammo_fs.ammo_status_gain_colour_R
		g = ammo_fs and ammo_fs.ammo_status_gain_colour_G
		b = ammo_fs and ammo_fs.ammo_status_gain_colour_B
	end

	return string.format("{#color(%d,%d,%d)}%s{#reset()}", r or 255, g or 255, b or 255, text)
end

local function new_weapon_slots()
	return {
		{ reserve = 0, max_reserve = 0, clip = 0, max_clip = 0 },
		{ reserve = 0, max_reserve = 0, clip = 0, max_clip = 0 },
	}
end

local temp_local_slots = new_weapon_slots()
local temp_teammate_slots = new_weapon_slots()

local function read_weapon_ammo_slots(unit, slots)
	local unit_data_extension = ScriptUnit.has_extension(unit, "unit_data_system")

	if not unit_data_extension or not unit_data_extension.has_component then
		return 0
	end

	local count = 0

	for i = 1, #STATIC_WEAPON_SLOTS do
		local slot_name = STATIC_WEAPON_SLOTS[i]

		if unit_data_extension:has_component(slot_name) then
			local component = unit_data_extension:read_component(slot_name)
			local max_reserve = component and component.max_ammunition_reserve

			if max_reserve and max_reserve > 0 then
				count = count + 1

				local slot = slots[count]

				if not slot then
					slot = { reserve = 0, max_reserve = 0, clip = 0, max_clip = 0 }
					slots[count] = slot
				end

				slot.reserve = component.current_ammunition_reserve or 0
				slot.max_reserve = max_reserve
				slot.clip = AmmoUtility.current_ammo_in_clips(component)
				slot.max_clip = AmmoUtility.max_ammo_in_clips(component)
			end
		end
	end

	return count
end

local function player_ammo_percentage(slots, slot_count)
	if not slots or not slot_count or slot_count == 0 then
		return nil
	end

	local total = 0
	local max_total = 0

	for i = 1, slot_count do
		total = total + slots[i].reserve
		max_total = max_total + slots[i].max_reserve
	end

	if max_total <= 0 then
		return nil
	end

	return total / max_total
end

local function get_ammo_pickup_modifier()
	local state = Managers and Managers.state
	local game_mode_manager = state and state.game_mode
	local game_mode = game_mode_manager and game_mode_manager:game_mode()
	local havoc_extension = game_mode and game_mode.extension and game_mode:extension("havoc")
	local havoc_modifier = havoc_extension and havoc_extension:get_modifier_value("ammo_pickup_modifier")

	if havoc_modifier then
		return havoc_modifier
	end

	local difficulty = state and state.difficulty
	return difficulty and difficulty:get_ammo_modifier() or 1
end

local pickup_data_cache = {}

local function get_pickup_data(pickup_name, modifier)
	local data = pickup_data_cache[pickup_name]

	if not data then
		local source = Pickups.by_name[pickup_name]

		if not source or type(source.ammo_amount_func) ~= "function" then
			return nil
		end

		data = table.clone(source)
		pickup_data_cache[pickup_name] = data
	end

	data.modifier = modifier

	return data
end

local function predict_ammo_restore(slots, slot_count, pickup_data)
	if not slots or not slot_count or slot_count == 0 or not pickup_data then
		return 0, 0
	end

	local total_restored = 0
	local total_potential = 0

	for i = 1, slot_count do
		local slot = slots[i]
		local pickup_amount = pickup_data.ammo_amount_func(slot.max_reserve, slot.max_clip, pickup_data)

		if pickup_amount and pickup_amount > 0 then
			local missing_clip = math.max(0, slot.max_clip - slot.clip)
			local new_ammo_amount = math.min(slot.reserve + pickup_amount, slot.max_reserve + missing_clip)
			local restored = math.max(0, new_ammo_amount - slot.reserve)

			total_potential = total_potential + pickup_amount
			total_restored = total_restored + restored
		end
	end

	return total_restored, total_potential
end

local function find_most_needy_teammate(self_unit, local_percentage)
	local state = Managers and Managers.state
	local player_unit_spawn = state and state.player_unit_spawn
	local alive_players = player_unit_spawn and player_unit_spawn:alive_players()

	if not alive_players or not UISettings or not UISettings.archetype_font_icon then
		return nil
	end

	local most_needy = nil
	local lowest_percentage = math.huge

	for i = 1, #alive_players do
		local player = alive_players[i]
		local player_unit = mod.get_player_unit(player)

		if mod.player_is_usable(player) and player_unit and player_unit ~= self_unit and Unit.alive(player_unit) then
			local slot_count = read_weapon_ammo_slots(player_unit, temp_teammate_slots)
			local ammo_percentage = player_ammo_percentage(temp_teammate_slots, slot_count)

			if ammo_percentage and ammo_percentage < lowest_percentage then
				lowest_percentage = ammo_percentage

				local profile = player:profile()
				local archetype_name = profile and profile.archetype and profile.archetype.name

				most_needy = {
					player_unit = player_unit,
					percentage = local_percentage and math.max(0, local_percentage - ammo_percentage)
						or ammo_percentage,
					icon = archetype_name and UISettings.archetype_font_icon[archetype_name] or "",
					slot = player:slot(),
				}
			end
		end
	end

	return most_needy
end

local AMMO_STATUS_REFRESH_FRAMES = 10
local ammo_status_frame = -math.huge
local ammo_status_cache = {}

local STATUS_COLOUR_WASTED = { 255, 255, 255 }
local STATUS_COLOUR_TEAMMATE = { 255, 255, 255 }
local STATUS_COLOUR_TAKEALL = { 255, 255, 255 }

local function compute_ammo_status(status_fs, pickup_type, player_unit)
	local slot_count = read_weapon_ammo_slots(player_unit, temp_local_slots)

	if slot_count == 0 then
		return false
	end

	local pickup_data = get_pickup_data(pickup_type, get_ammo_pickup_modifier())

	if not pickup_data then
		return false
	end

	local gain, potential = predict_ammo_restore(temp_local_slots, slot_count, pickup_data)

	if not gain or potential <= 0 then
		return false
	end

	local waste = math.max(0, potential - gain)
	local local_percentage = player_ammo_percentage(temp_local_slots, slot_count)
	local status = "takeall"
	local needy_player = nil

	local margin = (status_fs.ammo_status_margin or 0) / 100

	local neediness_enabled = status_fs.ammo_status_show_most_needy or status_fs.ammo_status_circle_enable

	if neediness_enabled then
		needy_player = find_most_needy_teammate(player_unit, local_percentage)
	end

	local teammate_more_needy = needy_player and local_percentage and needy_player.percentage > margin

	local status_colour = STATUS_COLOUR_TAKEALL

	if status_fs.ammo_status_show_most_needy and teammate_more_needy then
		status = "teammate"
		status_colour = STATUS_COLOUR_TEAMMATE
		status_colour[1] = status_fs.ammo_status_orange_colour_R or 255
		status_colour[2] = status_fs.ammo_status_orange_colour_G or 255
		status_colour[3] = status_fs.ammo_status_orange_colour_B or 255
	elseif waste > 0 then
		status = "wasted"
		status_colour = STATUS_COLOUR_WASTED
		status_colour[1] = status_fs.ammo_status_red_colour_R or 255
		status_colour[2] = status_fs.ammo_status_red_colour_G or 255
		status_colour[3] = status_fs.ammo_status_red_colour_B or 255
	else
		status_colour[1] = status_fs.ammo_status_green_colour_R or 255
		status_colour[2] = status_fs.ammo_status_green_colour_G or 255
		status_colour[3] = status_fs.ammo_status_green_colour_B or 255
	end

	return {
		gain = gain,
		waste = waste,
		potential = potential,
		status = status,
		needy_player = needy_player,
		teammate_more_needy = teammate_more_needy,
		local_percentage = local_percentage,
		colour = status_colour,
	}
end

local function update_ammo_status(marker, unit, player_unit)
	if not marker or not unit or not player_unit or not Unit.alive(player_unit) then
		return
	end

	marker.ammo_status = nil

	if marker.widget and marker.widget.style and marker.widget.style.ammo_needy_icon then
		marker.widget.content.ammo_needy_icon = ""
	end

	if marker.widget and marker.widget.style and marker.widget.style.ammo_status_circle then
		marker.widget.content.ammo_status_circle_visible = false
	end

	if marker.widget and marker.widget.style and marker.widget.style.marker_text_ammo_med then
		marker.widget.content.marker_text_ammo_med = ""
	end

	local status_fs = mod.frame_settings

	if status_fs and status_fs.ammo_status_enable == false then
		return
	end

	if
		not status_fs.ammo_status_colours_enable
		and not status_fs.ammo_status_numeric_enable
		and not status_fs.ammo_status_show_most_needy
		and not status_fs.ammo_status_circle_enable
	then
		return
	end

	local pickup_type = marker.pickup_type or mod.get_marker_pickup_type(marker) or (marker.data and marker.data.type)

	if
		pickup_type ~= "small_clip"
		and pickup_type ~= "large_clip"
		and pickup_type ~= "ammo_cache_pocketable"
		and pickup_type ~= "ammo_cache_deployable"
	then
		return
	end

	local frame = mod._aio_frame

	if frame - ammo_status_frame >= AMMO_STATUS_REFRESH_FRAMES then
		ammo_status_frame = frame
		table.clear(ammo_status_cache)
	end

	local status = ammo_status_cache[pickup_type]

	if status == nil then
		status = compute_ammo_status(status_fs, pickup_type, player_unit) or false
		ammo_status_cache[pickup_type] = status
	end

	if status then
		marker.ammo_status = status
	end
end

local function apply_ammo_status_marker_visuals(marker)
	local status = marker.ammo_status
	local widget = marker.widget

	marker.ammo_status_dim = false

	if not status or not widget or not widget.style then
		return
	end

	local status_fs = mod.frame_settings

	if status_fs.ammo_status_dim_unwanted_enable and status.status ~= "takeall" then
		marker.ammo_status_dim = true
	end

	if status_fs.ammo_status_colours_enable and widget.style.ring then
		if status.status == "wasted" then
			mod.set_colour_argb(
				widget.style.ring.color,
				255,
				status_fs.ammo_status_red_colour_R,
				status_fs.ammo_status_red_colour_G,
				status_fs.ammo_status_red_colour_B
			)
		elseif status.status == "teammate" then
			mod.set_colour_argb(
				widget.style.ring.color,
				255,
				status_fs.ammo_status_orange_colour_R,
				status_fs.ammo_status_orange_colour_G,
				status_fs.ammo_status_orange_colour_B
			)
		else
			mod.set_colour_argb(
				widget.style.ring.color,
				255,
				status_fs.ammo_status_green_colour_R,
				status_fs.ammo_status_green_colour_G,
				status_fs.ammo_status_green_colour_B
			)
		end
	end

	local circle_style = widget.style.ammo_status_circle
	local needy_icon_style = widget.style.ammo_needy_icon

	if circle_style then
		widget.content.ammo_needy_icon = ""

		if status_fs.ammo_status_circle_enable then
			local circle_status = status.teammate_more_needy and "teammate" or status.status
			local teammate_status = status_fs.ammo_status_show_most_needy and circle_status == "teammate"

			if circle_status == "wasted" then
				mod.set_colour_argb(
					circle_style.color,
					255,
					status_fs.ammo_status_red_colour_R,
					status_fs.ammo_status_red_colour_G,
					status_fs.ammo_status_red_colour_B
				)
			elseif circle_status == "teammate" then
				mod.set_colour_argb(
					circle_style.color,
					255,
					status_fs.ammo_status_orange_colour_R,
					status_fs.ammo_status_orange_colour_G,
					status_fs.ammo_status_orange_colour_B
				)
			else
				mod.set_colour_argb(
					circle_style.color,
					255,
					status_fs.ammo_status_green_colour_R,
					status_fs.ammo_status_green_colour_G,
					status_fs.ammo_status_green_colour_B
				)
			end

			widget.content.ammo_status_circle_visible = true

			local circle_size = AMMO_STATUS_CIRCLE_SIZE[1] * marker.scale
			local bg_size = widget.style.background and widget.style.background.size or DEFAULT_BACKGROUND_SIZE
			local circle_offset_x = bg_size[1] * 0.4 - circle_size * 0.5
			local circle_offset_y = -bg_size[2] * 0.4 + circle_size * 0.5

			circle_style.offset[1] = circle_offset_x
			circle_style.offset[2] = circle_offset_y
			circle_style.offset[3] = 12

			local glow_style = widget.style.ammo_status_circle_glow
			if glow_style then
				glow_style.offset[1] = circle_offset_x
				glow_style.offset[2] = circle_offset_y
				glow_style.offset[3] = 11
				glow_style.visible = not teammate_status
			end

			local shadow_style = widget.style.ammo_status_circle_shadow
			if shadow_style then
				shadow_style.offset[1] = circle_offset_x
				shadow_style.offset[2] = circle_offset_y
				shadow_style.offset[3] = 13
				shadow_style.visible = not teammate_status
			end

			local needy = status.needy_player

			if
				status_fs.ammo_status_show_most_needy
				and teammate_status
				and needy
				and needy.icon
				and needy.icon ~= ""
				and needy_icon_style
			then
				local player_colour = UISettings.player_slot_colors[needy.slot]

				if player_colour then
					mod.set_colour(needy_icon_style.text_color, player_colour)
				end

				needy_icon_style.size[1] = circle_size
				needy_icon_style.size[2] = circle_size
				needy_icon_style.font_size = circle_size * 0.7
				needy_icon_style.offset[1] = circle_offset_x
				needy_icon_style.offset[2] = circle_offset_y
				needy_icon_style.offset[3] = 13

				widget.content.ammo_needy_icon = needy.icon
				widget.content.ammo_status_circle = "content/ui/materials/hud/interactions/frames/mission_back"
			end
		else
			widget.content.ammo_status_circle_visible = false
		end
	end

	local is_direct_ammo_pickup = marker.pickup_type == "small_clip" or marker.pickup_type == "large_clip"
	local marker_text_style = widget.style.marker_text_ammo_med

	if not marker_text_style then
		return
	end

	if status_fs.ammo_status_numeric_enable and status_fs.ammo_status_marker_text_enable and is_direct_ammo_pickup then
		if (status_fs.ammo_status_show_gain and status.gain) or (status_fs.ammo_status_show_waste and status.waste) then
			if marker._aio_ammo_text_status ~= status or marker._aio_ammo_text_version ~= mod._settings_version then
				local numeric_parts = temp_numeric_parts
				local numeric_count = 0

				table.clear(numeric_parts)

				if status.status == "teammate" and status.needy_player then
					local needy = status.needy_player
					local player_unit = needy.player_unit

					if player_unit and Unit.alive(player_unit) then
						local needy_slot = needy.slot
						local needy_colour = needy_slot and UISettings.player_slot_colors[needy_slot]

						if needy_colour then
							numeric_count = numeric_count + 1
							numeric_parts[numeric_count] = string.format(
								"{#color(%d,%d,%d)}%s{#reset()}",
								needy_colour and needy_colour[2] or 255,
								needy_colour and needy_colour[3] or 255,
								needy_colour and needy_colour[4] or 255,
								needy.icon
							) .. " (+" .. math.ceil((needy.percentage or 0) * 100) .. "%)"
						end
					end
				end

				if status_fs.ammo_status_show_gain and status.gain then
					numeric_count = numeric_count + 1
					numeric_parts[numeric_count] = mod.ammo_status_colour_markup("+" .. status.gain, "gain")
				end

				if status_fs.ammo_status_show_waste and status.waste then
					numeric_count = numeric_count + 1
					numeric_parts[numeric_count] = mod.ammo_status_colour_markup("(-" .. status.waste .. ")", "waste")
				end

				marker._aio_ammo_text = table.concat(numeric_parts, " ")
				marker._aio_ammo_text_status = status
				marker._aio_ammo_text_version = mod._settings_version
			end

			widget.content.marker_text_ammo_med = marker._aio_ammo_text or ""

			local font_size = (status_fs.ammo_status_text_font_size or 22) * marker.scale

			marker_text_style.font_size = font_size
			marker_text_style.default_font_size = font_size

			local text_size = marker_text_style.size

			if text_size then
				text_size[1] = status_fs.ammo_status_text_width or 500
				text_size[2] = 64
			else
				marker_text_style.size = { status_fs.ammo_status_text_width or 500, 64 }
			end

			marker_text_style.word_wrap = false
			marker_text_style.text_horizontal_alignment = "center"
			marker_text_style.text_vertical_alignment = "center"

			local position = status_fs.ammo_status_text_position or "Top"
			local extra_offset = status_fs.ammo_status_text_offset or 0
			local bg_size = widget.style.background and widget.style.background.size or DEFAULT_BACKGROUND_SIZE

			marker_text_style.offset[1] = 0
			marker_text_style.offset[2] = 0
			marker_text_style.offset[3] = 10

			if position == "Bottom" then
				marker_text_style.offset[2] = bg_size[2] / 2 + extra_offset
			elseif position == "Top" then
				marker_text_style.offset[2] = -bg_size[2] / 2 - extra_offset
			elseif position == "Left" then
				marker_text_style.offset[1] = -bg_size[1] / 2 - extra_offset
			elseif position == "Right" then
				marker_text_style.offset[1] = bg_size[1] / 2 + extra_offset
			end
		else
			widget.content.marker_text_ammo_med = ""
		end
	elseif is_direct_ammo_pickup then
		widget.content.marker_text_ammo_med = ""
	end
end

mod.check_recolorstimms = function()
	if fs.recolor_stimm_compat_enable then
		local dmf = get_mod("DMF")
		local _disabled_mods = dmf:get("disabled_mods_list") or {}

		if _disabled_mods["RecolorStimms"] then
			mod.RecolorStimms = nil
			return
		end

		mod.RecolorStimms = get_mod("RecolorStimms") or nil
	else
		mod.RecolorStimms = nil
	end
end

local get_max_distance = function(is_med_station)
	local max_distance = is_med_station and fs.med_station_max_distance or fs.ammo_med_max_distance

	return tonumber(max_distance) or fs.ammo_med_max_distance or 0
end

local med_crate_decals = mod:persistent_table("med_crate_decals")
local med_crate_units = mod:persistent_table("med_crate_units")

local ProximityHeal = require("scripts/extension_systems/proximity/side_relation_gameplay_logic/proximity_heal")

ProximityHeal._cb_world_markers_list_request = function(self, world_markers)
	self._world_markers_list = world_markers
end

mod:hook_safe(ProximityHeal, "update", function(self, dt, t)
	local unit = self and self._unit

	if unit and not med_crate_units[unit] then
		med_crate_units[unit] = true
	end
end)

local med_crate_estimates = mod:persistent_table("med_crate_estimates")

local DEFAULT_MED_CRATE_HEAL_RESERVE = 500
local DEFAULT_MED_CRATE_HEAL_TIME = 300

local function get_med_crate_init_data_value(key, fallback)
	local init_data = medical_crate_config.proximity_init_data
	local value = init_data and init_data[key]

	if value == nil then
		value = medical_crate_config[key]
	end

	if value == nil then
		return fallback
	end

	return value
end

local function get_med_crate_heal_reserve()
	return get_med_crate_init_data_value("optional_heal_reserve", DEFAULT_MED_CRATE_HEAL_RESERVE)
end

local function get_med_crate_heal_time()
	return get_med_crate_init_data_value("optional_heal_time", DEFAULT_MED_CRATE_HEAL_TIME)
end

local function improved_medical_crate_modifier()
	if mod.check_players_talents_for_Field_Improvisation() then
		local improved_settings = BuffSettings.keyword_settings[BuffSettings.keywords.improved_medical_crate]

		if improved_settings and improved_settings.heal_multiplier then
			return improved_settings.heal_multiplier
		end
	end

	return 1
end

local function player_heal_multipliers(player_unit)
	local unit_data_extension = ScriptUnit.has_extension(player_unit, "unit_data_system")

	if not unit_data_extension then
		return 1, 1, true
	end

	if unit_data_extension.has_component and unit_data_extension:has_component("character_state") then
		local character_state_component = unit_data_extension:read_component("character_state")

		if character_state_component and PlayerUnitStatus.is_knocked_down(character_state_component) then
			return get_med_crate_init_data_value("knock_down_player_heal_speed_multiplier", 0.1),
				get_med_crate_init_data_value("knock_down_player_heal_cost_multiplier", 0.3),
				true
		end
	end

	if unit_data_extension.has_component and unit_data_extension:has_component("disabled_character_state") then
		local disabled_state_component = unit_data_extension:read_component("disabled_character_state")

		if disabled_state_component and PlayerUnitStatus.is_consumed(disabled_state_component) then
			return 1, 1, false
		end
	end

	return 1, 1, true
end

local function get_med_crate_proximity_radius()
	local check_params = medical_crate_config.proximity_check_params

	if check_params and check_params.proximity_radius then
		return check_params.proximity_radius
	end

	return medical_crate_config.proximity_radius or 3
end

local function estimate_medcrate_consumption(unit, dt)
	if not dt or dt <= 0 then
		return 0
	end

	local state = Managers and Managers.state
	local player_unit_spawn = state and state.player_unit_spawn
	local alive_players = player_unit_spawn and player_unit_spawn:alive_players()

	if not alive_players then
		return 0
	end

	local crate_position = POSITION_LOOKUP and POSITION_LOOKUP[unit] or Unit.local_position(unit, 1)

	if not crate_position then
		return 0
	end

	local proximity_radius = get_med_crate_proximity_radius()
	local radius_squared = proximity_radius * proximity_radius
	local heal_rate_percentage = get_med_crate_init_data_value("heal_rate_percentage", 0.05)
	local heal_amount_modifier = improved_medical_crate_modifier()
	local total_consumed = 0

	for i = 1, #alive_players do
		local player = alive_players[i]
		local player_unit = mod.get_player_unit(player)

		if player_unit and POSITION_LOOKUP and POSITION_LOOKUP[player_unit] then
			local player_position = POSITION_LOOKUP[player_unit]

			if Vector3.distance_squared(crate_position, player_position) <= radius_squared then
				local health_extension = ScriptUnit.has_extension(player_unit, "health_system")

				if health_extension and health_extension:is_alive() then
					local max_health = health_extension:max_health()

					if max_health and max_health > 0 then
						local current_health = health_extension:current_health() or 0
						local missing_health = math.max(0, max_health - current_health)

						if missing_health > 0 then
							local speed_multiplier, cost_multiplier, can_heal = player_heal_multipliers(player_unit)

							if can_heal and speed_multiplier > 0 then
								local heal_amount = max_health
									* heal_rate_percentage
									* dt
									* heal_amount_modifier
									* speed_multiplier
								local health_added = math.min(missing_health, heal_amount)

								total_consumed = total_consumed + health_added * cost_multiplier
							end
						end
					end
				end
			end
		end
	end

	return total_consumed
end

mod.update_med_crate_estimates = function(unit)
	if not unit or not Unit.alive(unit) then
		return
	end

	local has_proximity_extension = not not ScriptUnit.has_extension(unit, "proximity_system")

	if has_proximity_extension then
		return
	end

	local gameplay_time = Managers.time:time("gameplay")
	local estimate_data = med_crate_estimates[unit]

	if not estimate_data then
		estimate_data = {
			amount_healed = 0,
			deployed_at = gameplay_time,
		}
		med_crate_estimates[unit] = estimate_data
	end

	if estimate_data.last_update_t == gameplay_time then
		return
	end

	estimate_data.last_update_t = gameplay_time

	local dt = Managers.time:delta_time("gameplay")
	local consumption = estimate_medcrate_consumption(unit, dt)

	if consumption and consumption > 0 then
		estimate_data.amount_healed = math.min(get_med_crate_heal_reserve(), estimate_data.amount_healed + consumption)
	end
end

mod.add_medkit_marker_and_proximity = function(self, unit)
	local marker_exists = false
	local world_markers = self and self._markers_by_id

	if world_markers then
		for _, marker in pairs(world_markers) do
			if marker.type == MarkerTemplate.name and marker.unit == unit then
				marker_exists = true
				break
			end
		end
	end

	if not marker_exists then
		Managers.event:trigger("add_world_marker_unit", MarkerTemplate.name, unit)
	end

	-- add proximity circle to medkits, thanks Raindish! (From NumericUI)
	if fs.display_med_ring == true and unit then
		local package_path = "content/levels/training_grounds/missions/mission_tg_basic_combat_01"
		local package_manager = Managers.package

		if not package_manager or not package_manager.has_loaded or not package_manager:has_loaded(package_path) then
			return
		end

		local decal_unit_name = "content/levels/training_grounds/fx/decal_aoe_indicator"

		local world = Unit.world(unit)
		local position = Unit.local_position(unit, 1)

		if world and position then
			local tx, ty, tz = Vector3.to_elements(position)
			tx = tonumber(string.format("%.2f", tx))
			ty = tonumber(string.format("%.2f", ty))
			tz = tonumber(string.format("%.2f", tz))
			local position_string = tostring(tx) .. "," .. tostring(ty) .. "," .. tostring(tz)

			if not med_crate_decals[position_string] or med_crate_decals[position_string] == nil then
				-- Create decal unit
				local decal_unit = World.spawn_unit_ex(world, decal_unit_name, nil, position + Vector3(0, 0, 0.1))

				if decal_unit then
					-- Set size of unit
					local diameter = get_med_crate_proximity_radius() * 2 + 1.5
					Unit.set_local_scale(decal_unit, 1, Vector3(diameter, diameter, 1))

					-- Set color of unit
					local material_value = Quaternion.identity()

					local field_improv_active = mod.check_players_talents_for_Field_Improvisation()

					if field_improv_active and fs.display_field_improv_colour == true then
						local r = fs.field_improv_colour_R / 255
						local g = fs.field_improv_colour_G / 255
						local b = fs.field_improv_colour_B / 255
						Quaternion.set_xyzw(material_value, r, g, b, 0.5)
					else
						Quaternion.set_xyzw(material_value, 0, 1, 0, 0.5)
					end

					Unit.set_vector4_for_material(decal_unit, "projector", "particle_color", material_value, true)
					Unit.set_scalar_for_material(decal_unit, "projector", "color_multiplier", 0.07)

					med_crate_decals[position_string] = {
						decal_unit,
						unit,
					}
				end
			end
		end
	end
end

local FIELD_IMPROV_TALENT = "veteran_better_deployables"

local FIELD_IMPROV_BUFF_KEYWORDS = {
	BuffSettings.keywords.improved_medical_crate,
	BuffSettings.keywords.improved_ammo_pickups,
}

local function has_field_improv_talent(player)
	local profile = mod.player_is_usable(player) and rawget(player, "_profile") or nil
	local talents = profile and profile.talents
	local talent_data = talents and talents[FIELD_IMPROV_TALENT]

	return talent_data ~= nil and talent_data ~= false
end

mod.check_players_talents_for_Field_Improvisation = function()
	local frame = mod._aio_frame

	if mod._field_improv_frame == frame then
		return mod._field_improv_cached
	end

	mod._field_improv_frame = frame

	local result = false
	local state = Managers and Managers.state
	local player_unit_spawn = state and state.player_unit_spawn
	local alive_players = player_unit_spawn and player_unit_spawn:alive_players()

	if alive_players then
		local buff_keywords = FIELD_IMPROV_BUFF_KEYWORDS

		for _, player in pairs(alive_players) do
			if player then
				if has_field_improv_talent(player) then
					result = true
					break
				end

				local player_unit = mod.get_player_unit(player)
				local buff_extension = player_unit and ScriptUnit.has_extension(player_unit, "buff_system")

				if buff_extension and buff_extension._keywords then
					for _, keyword in pairs(buff_keywords) do
						if buff_extension:has_keyword(keyword) then
							result = true
							break
						end
					end

					if result then
						break
					end
				end
			end
		end
	end

	mod._field_improv_cached = result

	return result
end

local function field_improv_pass_id(marker)
	return marker.type == MarkerTemplate.name and "field_improv" or "field_improv_ammo_med"
end

local function apply_field_improv_visuals(marker, field_improv_active)
	local widget = marker and marker.widget
	local style = widget and widget.style

	if not style then
		return
	end

	local status_fs = mod.frame_settings

	if field_improv_active and status_fs.display_field_improv_colour == true and style.ring then
		local r = fs.field_improv_colour_R
		local g = fs.field_improv_colour_G
		local b = fs.field_improv_colour_B
		mod.set_colour_argb(style.ring.color, 255, r, g, b)
	end

	local pass_id = field_improv_pass_id(marker)
	local pass_style = style[pass_id]

	if not pass_style then
		return
	end

	if pass_id == "field_improv_ammo_med" then
		if style.icon then
			pass_style.size[1] = style.icon.size[1]
			pass_style.size[2] = style.icon.size[2]
		end

		pass_style.offset[1] = 30 * marker.scale
	end

	widget.content[pass_id] = field_improv_active and status_fs.display_field_improv_icon == true and FIELD_IMPROV_ICON
		or ""
end

local ammo_med_pickup_types = {
	small_clip = true,
	large_clip = true,
	small_grenade = true,
	ammo_cache_pocketable = true,
	medical_crate_pocketable = true,
	medical_crate_deployable = true,
	ammo_cache_deployable = true,
}

mod.update_ammo_med_markers = function(self, marker)
	if not fs.mod_enabled then
		return
	end

	local frame = mod._aio_frame

	if mod._med_decal_frame ~= frame then
		mod._med_decal_frame = frame

		for posstr, array in pairs(med_crate_decals) do
			local unit = array[2]
			local decal_unit = array[1]
			local world

			if not Unit.alive(unit) and Unit.alive(decal_unit) then
				world = Unit.world(decal_unit)
			end

			if decal_unit and world then
				World.destroy_unit(world, decal_unit)
				med_crate_decals[posstr] = nil
			end

			if not Unit.alive(unit) and not Unit.alive(decal_unit) then
				med_crate_decals[posstr] = nil
			end
		end
	end

	if marker and self then
		local unit = marker.unit
		local player = mod.get_local_player()
		local player_unit = mod.get_player_unit(player)

		local is_native_med_crate = marker.type == "interaction"
			and marker.data
			and marker.data._active_interaction_type == "deployable_marker"

		if is_native_med_crate then
			marker.markers_aio_type = "ammo_med"
			marker.aio_suppress = true
			return
		end

		local pickup_type = mod.get_marker_pickup_type(marker)

		local data = marker.data
		local data_type = data and data.type

		local is_health_station = unit and mod.get_marker_extension(marker, "health_station_system") or nil

		local is_med_station = (data and data._active_interaction_type == "health_station")
			or is_health_station
			or false

		marker.aio_med_station = is_med_station

		if
			pickup_type and ammo_med_pickup_types[pickup_type]
			or data_type and ammo_med_pickup_types[data_type]
			or marker.type == MarkerTemplate.name
			or is_med_station
		then
			local max_distance = get_max_distance(is_med_station)

			marker.markers_aio_type = "ammo_med"

			marker.pickup_type = pickup_type

			marker.aio_check_line_of_sight = fs.ammo_med_require_line_of_sight

			update_ammo_status(marker, unit, player_unit)

			local widget = marker.widget

			if not widget or not widget.style or not widget.content then
				return
			end

			mod.set_colour_argb(widget.style.icon.color, 255, 255, 255, 255)

			mod.set_colour(marker.widget.style.background.color, mod.lookup_colour(fs.marker_background_colour))

			marker.template.screen_clamp = fs.ammo_med_keep_on_screen
			marker.block_screen_clamp = false

			self._marker_templates[MarkerTemplate.name] = MarkerTemplate

			local ammo_max_distance = tonumber(fs.ammo_med_max_distance) or 0
			local med_max_distance = tonumber(fs.med_station_max_distance) or 0
			local interaction_max_distance = math.max(ammo_max_distance, med_max_distance)

			HUDElementInteractionSettings.max_spawn_distance_sq = interaction_max_distance * interaction_max_distance

			marker.template.max_distance = max_distance
			marker.template.fade_settings.distance_max = max_distance
			marker.template.fade_settings.distance_min = max_distance - (marker.template.evolve_distance or 0) * 8

			if is_med_station then
				marker.aio_check_line_of_sight = fs.med_station_require_line_of_sight

				local health_station_extension = is_health_station

				local remaining_charges = health_station_extension and health_station_extension._charge_amount or 0

				if
					marker.widget
					and marker.widget.style
					and marker.widget.style.marker_text_ammo_med
					and marker.widget.style.icon
					and marker.widget.style.icon.size[1]
				then
					--marker.widget.style.marker_text.font_size = marker.widget.style.icon.size[1]
				end

				if marker.widget.style.marker_text_ammo_med then
					marker.widget.style.marker_text_ammo_med.font_size = 40 * marker.scale
					marker.widget.style.marker_text_ammo_med.default_font_size = 40 * marker.scale
				end

				if fs.display_med_charges == true then
					local charge_text = remaining_charges == nil and "nil" or tostring(remaining_charges)

					if marker._aio_charge_text ~= charge_text or marker._aio_charge_text_widget ~= marker.widget then
						marker._aio_charge_text = charge_text
						marker._aio_charge_text_widget = marker.widget
					end

					marker.widget.content.marker_text_ammo_med = marker._aio_charge_text
				end

				if fs.change_colour_for_ammo_charges == true then
					if remaining_charges == 4 then
						mod.set_colour_argb(
							marker.widget.style.background.color,
							255,
							fs.charges_4_colour_R,
							fs.charges_4_colour_G,
							fs.charges_4_colour_B
						)
					elseif remaining_charges == 3 then
						mod.set_colour_argb(
							marker.widget.style.background.color,
							255,
							fs.charges_3_colour_R,
							fs.charges_3_colour_G,
							fs.charges_3_colour_B
						)
					elseif remaining_charges == 2 then
						mod.set_colour_argb(
							marker.widget.style.background.color,
							255,
							fs.charges_2_colour_R,
							fs.charges_2_colour_G,
							fs.charges_2_colour_B
						)
					elseif remaining_charges == 1 then
						mod.set_colour_argb(
							marker.widget.style.background.color,
							255,
							fs.charges_1_colour_R,
							fs.charges_1_colour_G,
							fs.charges_1_colour_B
						)
					end
				end

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					100,
					fs.med_crate_colour_R,
					fs.med_crate_colour_G,
					fs.med_crate_colour_B
				)
			end

			local field_improv_active = mod.check_players_talents_for_Field_Improvisation()

			if pickup_type == "ammo_cache_deployable" or data_type == "ammo_cache_deployable" then
				local state = Managers and Managers.state
				local game_session_manager = state and state.game_session
				local game_session = game_session_manager and game_session_manager:game_session()
				local unit_spawner = state and state.unit_spawner
				local game_object_id = unit and Unit.alive(unit) and unit_spawner and unit_spawner:game_object_id(unit)
					or nil
				local remaining_charges = game_session
					and game_object_id
					and GameSession.game_object_field(game_session, game_object_id, "charges")

				if marker.widget and marker.widget.style then
					if fs.display_ammo_charges == true and marker.widget.content then
						local charge_text = remaining_charges == nil and "nil" or tostring(remaining_charges)

						if
							marker._aio_charge_text ~= charge_text
							or marker._aio_charge_text_widget ~= marker.widget
						then
							marker._aio_charge_text = charge_text
							marker._aio_charge_text_widget = marker.widget
						end

						marker.widget.content.marker_text_ammo_med = marker._aio_charge_text
					end

					if fs.change_colour_for_ammo_charges == true and marker.widget.style.background then
						if remaining_charges == 4 then
							mod.set_colour_argb(
								marker.widget.style.background.color,
								255,
								fs.charges_4_colour_R,
								fs.charges_4_colour_G,
								fs.charges_4_colour_B
							)
						elseif remaining_charges == 3 then
							mod.set_colour_argb(
								marker.widget.style.background.color,
								255,
								fs.charges_3_colour_R,
								fs.charges_3_colour_G,
								fs.charges_3_colour_B
							)
						elseif remaining_charges == 2 then
							mod.set_colour_argb(
								marker.widget.style.background.color,
								255,
								fs.charges_2_colour_R,
								fs.charges_2_colour_G,
								fs.charges_2_colour_B
							)
						elseif remaining_charges == 1 then
							mod.set_colour_argb(
								marker.widget.style.background.color,
								255,
								fs.charges_1_colour_R,
								fs.charges_1_colour_G,
								fs.charges_1_colour_B
							)
						end
					end

					if marker.widget.style.icon then
						mod.set_colour_argb(
							marker.widget.style.icon.color,
							100,
							fs.ammo_crate_colour_R,
							fs.ammo_crate_colour_G,
							fs.ammo_crate_colour_B
						)
					end
				end
			end

			self.max_distance = max_distance
			marker.max_distance = max_distance

			if self.fade_settings then
				self.fade_settings.distance_max = max_distance
				self.fade_settings.distance_min = max_distance - (self.evolve_distance or 0) * 2
			end

			if pickup_type == "small_clip" or data_type == "small_clip" then
				mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.ammo_small_border_colour))
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/ammunition"

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					255,
					fs.ammo_small_colour_R,
					fs.ammo_small_colour_G,
					fs.ammo_small_colour_B
				)
			elseif pickup_type == "large_clip" or data_type == "large_clip" then
				mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.ammo_large_border_colour))
				if fs.ammo_med_markers_alternate_large_ammo_icon == true then
					marker.widget.content.icon = "content/ui/materials/icons/presets/preset_16"
				else
					marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/ammunition"
				end

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					255,
					fs.ammo_large_colour_R,
					fs.ammo_large_colour_G,
					fs.ammo_large_colour_B
				)
			elseif pickup_type == "small_grenade" or data_type == "small_grenade" then
				mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.grenade_border_colour))
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/grenade"

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					255,
					fs.grenade_colour_R,
					fs.grenade_colour_G,
					fs.grenade_colour_B
				)
			elseif pickup_type == "ammo_cache_pocketable" or data_type == "ammo_cache_pocketable" then
				mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.ammo_crate_border_colour))
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/pocketable_ammo"

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					255,
					fs.ammo_crate_colour_R,
					fs.ammo_crate_colour_G,
					fs.ammo_crate_colour_B
				)

				apply_field_improv_visuals(marker, field_improv_active)
			elseif pickup_type == "ammo_cache_deployable" or data_type == "ammo_cache_deployable" then
				if marker.widget.style.ring then
					mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.ammo_crate_border_colour))
				end
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/pocketable_ammo"

				apply_field_improv_visuals(marker, field_improv_active)

				if marker.widget.style.marker_text_ammo_med then
					marker.widget.style.marker_text_ammo_med.font_size = 40 * marker.scale
					marker.widget.style.marker_text_ammo_med.default_font_size = 40 * marker.scale
				end
			elseif pickup_type == "medical_crate_pocketable" or data_type == "medical_crate_pocketable" then
				if marker.widget.style.ring then
					mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.med_crate_border_colour))
				end
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/pocketable_medkit"

				mod.set_colour_argb(
					marker.widget.style.icon.color,
					255,
					fs.med_crate_colour_R,
					fs.med_crate_colour_G,
					fs.med_crate_colour_B
				)
				apply_field_improv_visuals(marker, field_improv_active)
			elseif
				pickup_type == "medical_crate_deployable"
				or marker.type == MarkerTemplate.name
				or data_type == "medical_crate_deployable"
			then
				if marker.widget.style.ring then
					mod.set_colour(marker.widget.style.ring.color, mod.lookup_colour(fs.med_crate_border_colour))
				end
				marker.widget.content.icon = "content/ui/materials/hud/interactions/icons/pocketable_medkit"

				apply_field_improv_visuals(marker, field_improv_active)

				if fs.display_med_charges == true then
					local is_crate = pickup_type == "medical_crate_deployable"
						or (data_type == "medical_crate_deployable")
						or marker.type == MarkerTemplate.name

					if is_crate then
						mod.update_med_crate_estimates(unit)

						if not marker.data then
							marker.data = {}
						end
						marker.data.type = "medical_crate_deployable"
					end

					local charges, is_estimate

					if unit and Unit.alive(unit) then
						charges, is_estimate = mod.get_proximityheal_medcrate_charges(unit)
					end

					if charges then
						if charges == math.huge then
							-- infinite
						else
							-- Show charges (healing left)
							local max_heal_reserve = get_med_crate_heal_reserve()
							local percentage = math.max(0, math.min(100, (charges / max_heal_reserve) * 100))
							local percentage_text = ""

							if not is_estimate then
								percentage_text = tostring(string.format("%.0f", percentage)) .. "%"
							elseif fs.display_med_crate_estimate == true then
								local range_low = math.floor(percentage / 20) * 20
								--percentage_text = "~" ..
								--tostring(range_low) .. "-" .. tostring(math.min(100, range_low + 20)) .. "%"
								percentage_text = "~" .. tostring(math.min(100, range_low + 20)) .. "%"
							end

							if
								marker._aio_med_percentage_text ~= percentage_text
								or marker._aio_med_percentage_widget ~= marker.widget
							then
								marker._aio_med_percentage_text = percentage_text
								marker._aio_med_percentage_widget = marker.widget
								marker.widget.content.marker_text = percentage_text
							end

							mod.set_colour_argb(
								marker.widget.style.icon.color,
								100,
								fs.med_crate_colour_R,
								fs.med_crate_colour_G,
								fs.med_crate_colour_B
							)
						end
					end
				end

				marker.draw = true
				marker.widget.alpha_multiplier = 1
			end

			apply_ammo_status_marker_visuals(marker)
		end
	end

	if mod._med_scan_frame ~= frame then
		mod._med_scan_frame = frame
		mod._med_scan_counter = (mod._med_scan_counter or 0) + 1

		if mod._med_scan_counter >= 60 then
			mod._med_scan_counter = 0

			for unit, _ in pairs(med_crate_units) do
				if not Unit.alive(unit) then
					med_crate_units[unit] = nil
				end
			end

			for unit, _ in pairs(med_crate_estimates) do
				if not Unit.alive(unit) then
					med_crate_estimates[unit] = nil
				end
			end

			local markers_by_id = self and self._markers_by_id
			if markers_by_id then
				for unit, _ in pairs(med_crate_units) do
					if Unit.alive(unit) then
						local has_marker = false
						for _, marker in pairs(markers_by_id) do
							if marker.type == MarkerTemplate.name and marker.unit == unit then
								has_marker = true
								break
							end
						end
						if not has_marker then
							Managers.event:trigger("add_world_marker_unit", MarkerTemplate.name, unit)
						end
					end
				end
			end
		end
	end
end

mod:hook(CLASS.HudElementWorldMarkers, "_create_widget", function(func, self, name, definition)
	local fs = mod.frame_settings

	-- add new marker text widget to definitions
	local marker_text_style = table.clone(UIFontSettings.header_2)

	marker_text_style.horizontal_alignment = "center"
	marker_text_style.vertical_alignment = "center"
	marker_text_style.size = {
		520,
		64,
	}
	marker_text_style.word_wrap = false
	marker_text_style.color = Color.terminal_text_header(255, true)
	marker_text_style.font_size = 20
	marker_text_style.offset = {
		0,
		0,
		10,
	}
	marker_text_style.text_color = Color.terminal_text_header(255, true)
	marker_text_style.text_horizontal_alignment = "center"
	marker_text_style.text_vertical_alignment = "center"
	marker_text_style.drop_shadow = true

	marker_text_style.font_type = fs.font_type

	local marker_text_pass = {
		pass_type = "text",
		style_id = "marker_text_ammo_med",
		value = "",
		value_id = "marker_text_ammo_med",
		style = marker_text_style,
		visibility_function = function(content, style)
			return content.marker_text_ammo_med ~= nil
		end,
	}

	definition.passes[#definition.passes + 1] = table.clone(marker_text_pass)
	definition.style.marker_text_ammo_med = table.clone(marker_text_style)
	definition.content.marker_text_ammo_med = ""

	-- add new icon for Field Improv talent
	local icon_size = {
		48,
		48,
	}
	local field_improv_style = {
		horizontal_alignment = "left",
		vertical_alignment = "center",
		size = icon_size,
		offset = {
			30,
			0,
			0,
		},
		color = {
			255,
			255,
			255,
			255,
		},
	}

	local field_improv_pass = {
		pass_type = "texture",
		style_id = "field_improv_ammo_med",
		value = "",
		value_id = "field_improv_ammo_med",
		style = field_improv_style,
		visibility_function = function(content, style)
			return content.field_improv_ammo_med ~= ""
		end,
	}

	definition.passes[#definition.passes + 1] = table.clone(field_improv_pass)
	definition.style.field_improv_ammo_med = table.clone(field_improv_style)
	definition.content.field_improv_ammo_med = ""

	local ammo_status_circle_glow_style = {
		horizontal_alignment = "center",
		vertical_alignment = "center",
		size = {
			AMMO_STATUS_CIRCLE_SIZE[1],
			AMMO_STATUS_CIRCLE_SIZE[2],
		},
		default_size = {
			AMMO_STATUS_CIRCLE_SIZE[1],
			AMMO_STATUS_CIRCLE_SIZE[2],
		},
		offset = {
			0,
			0,
			11,
		},
		color = {
			0,
			255,
			255,
			255,
		},
	}

	local ammo_status_circle_glow_pass = {
		pass_type = "texture",
		style_id = "ammo_status_circle_glow",
		value = "content/ui/materials/frames/inner_shadow_thin",
		value_id = "ammo_status_circle_glow",
		style = ammo_status_circle_glow_style,
		visibility_function = function(content, style)
			return content.ammo_status_circle_visible == true
		end,
	}

	local ammo_status_circle_style = {
		horizontal_alignment = "center",
		vertical_alignment = "center",
		size = {
			AMMO_STATUS_CIRCLE_SIZE[1],
			AMMO_STATUS_CIRCLE_SIZE[2],
		},
		default_size = {
			AMMO_STATUS_CIRCLE_SIZE[1],
			AMMO_STATUS_CIRCLE_SIZE[2],
		},
		offset = {
			0,
			0,
			12,
		},
		color = {
			255,
			255,
			255,
			255,
		},
	}

	local ammo_status_circle_pass = {
		pass_type = "texture",
		style_id = "ammo_status_circle",
		value = "content/ui/materials/hud/interactions/frames/mission_back",
		value_id = "ammo_status_circle",
		style = ammo_status_circle_style,
		visibility_function = function(content, style)
			return content.ammo_status_circle_visible == true
		end,
	}

	local ammo_status_circle_shadow_style = {
		horizontal_alignment = "center",
		vertical_alignment = "center",
		size = {
			AMMO_STATUS_CIRCLE_SIZE[1] * 0.5,
			AMMO_STATUS_CIRCLE_SIZE[2] * 0.5,
		},
		default_size = {
			AMMO_STATUS_CIRCLE_SIZE[1] * 0.5,
			AMMO_STATUS_CIRCLE_SIZE[2] * 0.5,
		},
		offset = {
			0,
			0,
			13,
		},
		color = {
			120,
			0,
			0,
			0,
		},
	}

	local ammo_status_circle_shadow_pass = {
		pass_type = "texture",
		style_id = "ammo_status_circle_shadow",
		value = "content/ui/materials/gradients/gradient_circular",
		value_id = "ammo_status_circle_shadow",
		style = ammo_status_circle_shadow_style,
		visibility_function = function(content, style)
			return content.ammo_status_circle_visible == true
		end,
	}

	definition.passes[#definition.passes + 1] = table.clone(ammo_status_circle_glow_pass)
	definition.style.ammo_status_circle_glow = table.clone(ammo_status_circle_glow_style)
	definition.content.ammo_status_circle_glow =
		"content/ui/materials/frames/achievements/wintrack_claimed_reward_display_background_glow"

	definition.passes[#definition.passes + 1] = table.clone(ammo_status_circle_pass)
	definition.style.ammo_status_circle = table.clone(ammo_status_circle_style)
	definition.content.ammo_status_circle = "content/ui/materials/hud/interactions/frames/mission_back"
	definition.content.ammo_status_circle_visible = false

	definition.passes[#definition.passes + 1] = table.clone(ammo_status_circle_shadow_pass)
	definition.style.ammo_status_circle_shadow = table.clone(ammo_status_circle_shadow_style)
	definition.content.ammo_status_circle_shadow = "content/ui/materials/gradients/gradient_circular"

	local needy_icon_style = table.clone(UIFontSettings.header_2)

	needy_icon_style.horizontal_alignment = "center"
	needy_icon_style.vertical_alignment = "center"
	needy_icon_style.size = {
		64,
		64,
	}
	needy_icon_style.color = Color.terminal_text_header(255, true)
	needy_icon_style.font_size = 40
	needy_icon_style.offset = {
		40,
		0,
		11,
	}
	needy_icon_style.text_color = Color.terminal_text_header(255, true)
	needy_icon_style.text_horizontal_alignment = "center"
	needy_icon_style.text_vertical_alignment = "center"
	needy_icon_style.drop_shadow = true

	local needy_icon_pass = {
		pass_type = "text",
		style_id = "ammo_needy_icon",
		value = "",
		value_id = "ammo_needy_icon",
		style = needy_icon_style,
		visibility_function = function(content, style)
			return content.ammo_needy_icon ~= nil and content.ammo_needy_icon ~= ""
		end,
	}

	definition.passes[#definition.passes + 1] = table.clone(needy_icon_pass)
	definition.style.ammo_needy_icon = table.clone(needy_icon_style)
	definition.content.ammo_needy_icon = ""

	-- ADD NEW MARKER DISTANCE TEXT
	-- add new marker text widget to definitions
	local marker_distance_text_style = table.clone(UIFontSettings.header_2)

	marker_distance_text_style.horizontal_alignment = "center"
	marker_distance_text_style.vertical_alignment = "center"
	marker_distance_text_style.size = {
		64,
		64,
	}
	marker_distance_text_style.color = Color.terminal_text_header(255, true)
	marker_distance_text_style.font_size = 16
	marker_distance_text_style.offset = {
		0,
		marker_distance_text_style.size[1] / 2,
		1,
	}
	marker_distance_text_style.text_color = Color.terminal_text_header(255, true)
	marker_distance_text_style.text_horizontal_alignment = "center"
	marker_distance_text_style.text_vertical_alignment = "center"
	marker_distance_text_style.drop_shadow = true

	marker_distance_text_style.font_type = fs.font_type

	local marker_distance_text_pass = {
		pass_type = "text",
		style_id = "marker_distance_text",
		value = "",
		value_id = "marker_distance_text",
		style = marker_distance_text_style,
		visibility_function = function(content, style)
			return content.marker_distance_text ~= nil
		end,
	}

	definition.passes[#definition.passes + 1] = table.clone(marker_distance_text_pass)
	definition.style.marker_distance_text = table.clone(marker_distance_text_style)
	definition.content.marker_distance_text = ""

	return func(self, name, definition)
end)

mod.get_proximityheal_medcrate_charges = function(unit)
	local proximity_extension = ScriptUnit.has_extension(unit, "proximity_system")
	if proximity_extension and proximity_extension._relation_data then
		for _, data in pairs(proximity_extension._relation_data) do
			if data.logic then
				for _, logic in pairs(data.logic) do
					if logic and logic._heal_reserve ~= nil and logic._amount_of_damage_healed ~= nil then
						if logic._heal_reserve then
							local remaining = logic._heal_reserve - logic._amount_of_damage_healed
							return math.max(0, remaining)
						else
							return math.huge
						end
					end
				end
			end
		end
	end

	local game_session = Managers.state.game_session and Managers.state.game_session:game_session()
	local game_object_id = Managers.state.unit_spawner and Managers.state.unit_spawner:game_object_id(unit)
	if game_session and game_object_id then
		if
			GameSession.has_game_object_field(game_session, game_object_id, "heal_reserve")
			and GameSession.has_game_object_field(game_session, game_object_id, "amount_of_damage_healed")
		then
			local heal_reserve = GameSession.game_object_field(game_session, game_object_id, "heal_reserve")
			local amount_healed = GameSession.game_object_field(game_session, game_object_id, "amount_of_damage_healed")
			if heal_reserve and amount_healed then
				return math.max(0, heal_reserve - amount_healed)
			end
			local charges = GameSession.game_object_field(game_session, game_object_id, "charges")
			if charges then
				return charges
			end
		end
	end

	local estimate_data = med_crate_estimates[unit]

	if estimate_data and estimate_data.amount_healed ~= nil then
		local max_heal_reserve = get_med_crate_heal_reserve()
		local remaining = math.max(0, max_heal_reserve - estimate_data.amount_healed)

		local heal_time = get_med_crate_heal_time()
		local deployed_at = estimate_data.deployed_at

		if heal_time and deployed_at then
			local elapsed = math.max(0, Managers.time:time("gameplay") - deployed_at)
			local life_fraction = math.max(0, math.min(1, 1 - elapsed / heal_time))
			remaining = math.min(remaining, max_heal_reserve * life_fraction)
		end

		return remaining, true
	end

	return nil
end
