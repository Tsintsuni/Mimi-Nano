extends RefCounted

## Stable per-game key shared by screen layouts, shaders, flash guard overrides
## and cheats. Matches StateStore's system + normalized-path hashing so keys stay
## deterministic across runs without leaking raw absolute paths into config keys.


static func make(system_name: String, rom_path: String) -> String:
	var normalized := rom_path.replace("\\", "/").to_lower()
	var digest := ("%s|%s" % [system_name, normalized]).sha256_text().substr(0, 8)
	var stem := rom_path.get_file().get_basename()
	var safe := _sanitize_stem(stem)
	return "%s-%s" % [safe, digest]


static func _sanitize_stem(raw: String) -> String:
	var out := ""
	for index in raw.length():
		var ch := raw.substr(index, 1)
		var code := ch.unicode_at(0)
		if (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122):
			out += ch
		elif ch in [" ", "_", "-", ".", "(", ")", "'", ",", "&", "+"]:
			out += ch
		else:
			out += "_"
	out = out.strip_edges().trim_suffix(".").strip_edges()
	if out.is_empty():
		out = "game"
	if out.length() > 80:
		out = out.substr(0, 80).strip_edges()
	return out
