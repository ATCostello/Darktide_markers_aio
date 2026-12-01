local mod = get_mod("markers_aio")

local PACKAGES = {
	"packages/ui/views/options_view/options_view",
	"packages/ui/material_sets/circumstances",
	"packages/ui/hud/world_markers/world_markers",
	"packages/ui/hud/interaction/interaction",
	"packages/ui/hud/smart_tagging/smart_tagging",
	"content/levels/ui/crafting_view_sacrifice/world",
	"content/levels/ui/store/store",
	"content/levels/ui/havoc/havoc",
	"content/levels/ui/penances/world",
	"content/levels/ui/training_grounds/training_grounds",
	"content/levels/training_grounds/missions/mission_tg_basic_combat_01",
	"content/levels/ui/expedition/world",
	"packages/ui/views/scanner_display_view/scanner_display_view",
	"packages/ui/views/system_view/system_view",
	"packages/ui/views/mission_voting_view/mission_voting_view",
	"packages/ui/views/inventory_background_view/inventory_background_view",
}

local function get_reference_name()
	if not mod or type(mod.get_name) ~= "function" then
		return
	end

	local name = mod:get_name()

	if type(name) ~= "string" or name == "" then
		return
	end

	return "DMF/" .. name .. "_keep_loaded"
end

local function hold_package(package_name)
	local package_manager = Managers and Managers.package
	local application = Application

	if
		type(package_name) ~= "string"
		or package_name == ""
		or not package_manager
		or type(package_manager.reference_count) ~= "function"
		or type(package_manager.load) ~= "function"
		or not application
		or type(application.can_get_resource) ~= "function"
	then
		return
	end

	local reference_name = get_reference_name()

	if not reference_name or package_manager:reference_count(package_name, reference_name) > 0 then
		return
	end

	if not application.can_get_resource("package", package_name) then
		return
	end

	package_manager:load(package_name, reference_name)
end

local function hold_packages(packages)
	packages = packages or PACKAGES

	if type(packages) ~= "table" then
		return
	end

	for i = 1, #packages do
		hold_package(packages[i])
	end
end

return hold_packages
