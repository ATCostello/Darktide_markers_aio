local mod = get_mod("markers_aio")

local ARCHETYPE_SYMBOLS = {
	veteran = "",
	zealot = "",
	psyker = "",
	ogryn = "",
	adamant = "",
	broker = "",
	cryptic = "",
	dauntless = "",
}

mod.get_archetype_symbol = function(archetype)
	return archetype and ARCHETYPE_SYMBOLS[archetype.name] or ""
end
