local mod = get_mod("markers_aio")
local fs = mod.frame_settings
local expedition_pickup_types = {
	-- grenades/call-ins
	"expedition_grenade_airstrike_pocketable",
	"expedition_grenade_artillery_strike_pocketable",
	"expedition_grenade_big_pocketable",
	"expedition_grenade_valkyrie_hover_pocketable",
	"expedition_deployable_force_field_pocketable",

	-- loot crates
	"expedition_loot_crate_tier_1",
	"expedition_loot_crate_tier_2",
	"expedition_loot_crate_tier_3",

	-- TECH REMNANTS
	"expedition_loot_small_tier_1",
	"expedition_loot_small_tier_2",
	"expedition_loot_small_tier_3",
	"expedition_loot_player_drop",

	-- RELIQUARIES
	"expedition_loot_heavy_tier_1",
	"expedition_loot_heavy_tier_2",
	"expedition_loot_heavy_tier_3",

	-- SALVAGE
	"expedition_currency_small_tier_1",
	"expedition_currency_small_tier_2",

	-- SYRINGES
	"expedition_effective_sprinting",
	"expedition_max_toughness",
	"expedition_time_syringe_timed",

	-- keys
	"expedition_common_key",
	"expedition_deadsider_key",
	"expedition_dataslate_key",
}

local expedition_pickup_type_set = {}

for i = 1, #expedition_pickup_types do
	expedition_pickup_type_set[expedition_pickup_types[i]] = true
end

local PICKUP_STYLE = {
	"expedition_pickups_colour_R",
	"expedition_pickups_colour_G",
	"expedition_pickups_colour_B",
}
local CURRENCY_STYLE = {
	"expedition_currency_colour_R",
	"expedition_currency_colour_G",
	"expedition_currency_colour_B",
}
local RELIQUARY_STYLE = {
	"expedition_reliquary_colour_R",
	"expedition_reliquary_colour_G",
	"expedition_reliquary_colour_B",
	"luggable_icon",
}
local REMNANT_STYLE = {
	"expedition_remnants_colour_R",
	"expedition_remnants_colour_G",
	"expedition_remnants_colour_B",
}
local CRATE_STYLE = {
	"expedition_crate_colour_R",
	"expedition_crate_colour_G",
	"expedition_crate_colour_B",
	"chest_icon",
}
local DEFAULT_STYLE = {
	"expedition_colour_R",
	"expedition_colour_G",
	"expedition_colour_B",
}

local expedition_styles = {}

for i = 1, #expedition_pickup_types do
	local pickup_type = expedition_pickup_types[i]
	local style = DEFAULT_STYLE

	if
		string.find(pickup_type, "expedition_grenade", 1, true)
		or pickup_type == "expedition_deployable_force_field_pocketable"
	then
		style = PICKUP_STYLE
	elseif string.find(pickup_type, "expedition_currency", 1, true) then
		style = CURRENCY_STYLE
	elseif string.find(pickup_type, "expedition_loot_heavy", 1, true) then
		style = RELIQUARY_STYLE
	elseif
		string.find(pickup_type, "expedition_loot_small", 1, true) or pickup_type == "expedition_loot_player_drop"
	then
		style = REMNANT_STYLE
	elseif string.find(pickup_type, "expedition_loot_crate", 1, true) then
		style = CRATE_STYLE
	end

	local border_key = "expedition_border_colour"

	if string.find(pickup_type, "tier_1", 1, true) then
		border_key = "expedition_border_colour_1"
	elseif string.find(pickup_type, "tier_2", 1, true) then
		border_key = "expedition_border_colour_2"
	elseif string.find(pickup_type, "tier_3", 1, true) then
		border_key = "expedition_border_colour_3"
	end

	expedition_styles[pickup_type] = {
		r = style[1],
		g = style[2],
		b = style[3],
		icon = style[4],
		border = border_key,
	}
end

mod.update_expedition_markers = function(self, marker)
	if not fs.mod_enabled or not marker or not self then
		return
	end

	local widget = marker.widget

	if not widget or not widget.style or not widget.content then
		return
	end

	local style = widget.style

	if not style.background or not style.icon or not style.ring then
		return
	end

	local template = marker.template

	if not template then
		return
	end

	local pickup_type = mod.get_marker_pickup_type(marker)

	if not pickup_type or not expedition_pickup_type_set[pickup_type] then
		return
	end

	local marker_style = expedition_styles[pickup_type]
	local pt = fs.per_type and fs.per_type.expedition

	if not marker_style or not pt then
		return
	end

	marker.pickup_type = pickup_type
	marker.draw = false
	widget.alpha_multiplier = 0
	marker.markers_aio_type = "expedition"

	mod.set_colour(style.background.color, mod.lookup_colour(fs.marker_background_colour))

	template.check_line_of_sight = pt.require_line_of_sight

	local max_distance = pt.max_distance

	template.max_distance = max_distance
	marker.max_distance = max_distance
	self.max_distance = max_distance
	template.screen_clamp = pt.keep_on_screen
	marker.block_screen_clamp = false

	mod.set_colour_argb(style.icon.color, 255, fs[marker_style.r], fs[marker_style.g], fs[marker_style.b])

	if marker_style.icon then
		widget.content.icon = fs[marker_style.icon]
	end

	mod.set_colour(style.ring.color, mod.lookup_colour(fs[marker_style.border]))
end
