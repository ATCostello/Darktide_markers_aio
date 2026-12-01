return {
	run = function()
		fassert(rawget(_G, "new_mod"), "`markers_aio` encountered an error loading the Darktide Mod Framework.")

		new_mod("markers_aio", {
			mod_script       = "markers_aio/scripts/mods/markers_aio/markers_aio",
			mod_data         = "markers_aio/scripts/mods/markers_aio/markers_aio_data",
			mod_localization = "markers_aio/scripts/mods/markers_aio/markers_aio_localization",
		})
	end,
	packages = {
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
        "packages/ui/views/inventory_background_view/inventory_background_view"
    },
}
