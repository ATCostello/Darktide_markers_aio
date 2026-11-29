local mod = get_mod("markers_aio")
local PlayerUnitStatus = require("scripts/utilities/attack/player_unit_status")
local fs = mod.frame_settings

local colour_keys = {
	servo_skull_default = {
		"servo_skull_default_colour_R",
		"servo_skull_default_colour_G",
		"servo_skull_default_colour_B",
	},
	servo_skull_stalled = {
		"servo_skull_stalled_colour_R",
		"servo_skull_stalled_colour_G",
		"servo_skull_stalled_colour_B",
	},
	servo_skull_active = {
		"servo_skull_active_colour_R",
		"servo_skull_active_colour_G",
		"servo_skull_active_colour_B",
	},
}

mod.update_servo_skull_markers = function(self, marker)
	if not fs.mod_enabled then
		return
	end

	if marker and self then
		local unit = marker.unit
		if not unit or type(unit) ~= "userdata" or not Unit.alive(unit) then
			return
		end

		local decoder_ext = mod.get_marker_extension(marker, "decoder_device_system")
		local is_finished = decoder_ext and decoder_ext:is_finished() or false
		local is_decoding_terminal = decoder_ext and decoder_ext:unit_is_enabled() and not is_finished

		if not is_decoding_terminal then
			return
		end

		local unit_data_extension = ScriptUnit.has_extension(unit, "unit_data_system")

		local widget = marker.widget
		if not widget or not widget.content or not widget.style or not widget.style.background or not widget.style.icon then
			return
		end

		local template = marker.template
		local pt = fs.per_type and fs.per_type.servo_skull

		if not template or not pt then
			return
		end

		marker.draw = false
		widget.alpha_multiplier = 0
		widget.visible = true

		marker.markers_aio_type = "servo_skull"

		mod.set_colour(widget.style.background.color, mod.lookup_colour(fs.marker_background_colour))
		template.check_line_of_sight = pt.require_line_of_sight
		template.max_distance = pt.max_distance
		template.screen_clamp = pt.keep_on_screen
		marker.block_screen_clamp = false

		local character_state_component = unit_data_extension and unit_data_extension:read_component("character_state")
			or nil
		if character_state_component and PlayerUnitStatus.is_ledge_hanging(character_state_component) then
			--
		else
			widget.content.icon = fs.decoding_icon
		end

		if template.icon_min_size and template.icon_max_size then
			template.icon_min_size[1] = 36
			template.icon_min_size[2] = 36
			template.icon_max_size[1] = 48
			template.icon_max_size[2] = 48
		end

		local colour_type = "servo_skull_default"
		local border_key = "servo_skull_border_colour"
		marker.servo_skull_pulse = false

		if decoder_ext:wait_for_restart() then
			colour_type = "servo_skull_stalled"
			border_key = "servo_skull_stalled_border_colour"
			marker.servo_skull_pulse = fs.servo_skull_pulse_when_stalled
			if fs and fs.servo_skull_equipped then
				widget.content.icon = fs.servo_skull_icon
			end
		elseif decoder_ext:started_decode() and not is_finished and decoder_ext:is_minigame_active() then
			colour_type = "servo_skull_active"
			border_key = "servo_skull_active_border_colour"
			marker.servo_skull_pulse = false
			if fs and fs.servo_skull_equipped then
				widget.content.icon = fs.servo_skull_icon
			end
		end

		if widget.style.ring then
			mod.set_colour(widget.style.ring.color, mod.lookup_colour(fs[border_key]))
		end

		local keys = colour_keys[colour_type]

		mod.set_colour_argb(
			widget.style.icon.color,
			255,
			fs[keys[1]],
			fs[keys[2]],
			fs[keys[3]]
		)

		marker.draw = true
		if not widget.removed then
			widget.alpha_multiplier = 1
		end
	end
end
