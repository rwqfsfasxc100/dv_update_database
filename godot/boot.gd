extends SceneTree

class_name BootSceneTree

func _initialize() -> void:
	multiplayer_poll = false
	
	var scene_path : String = OS.get_executable_path().get_base_dir() + "/runner.gd"
	var file : File = File.new()
	var scene : Node = RUNNER.new(self)
	root.add_child(scene)
	scene.run()

class RUNNER:
	extends Node
	
	# Max size of topic pages
	# Cannot exceed 100, no point going lower except for testing
	const page_size = 100
	
	var tree : SceneTree = null
	
	var download_urls : Dictionary = Dictionary()
	
	func _init(t : SceneTree) -> void:
		tree = t
	
	var file : File = File.new()
	var dir : Directory = Directory.new()
	
	var base_exe_path : String = OS.get_executable_path().get_base_dir()
	var exe_path : String = base_exe_path + "/"
	var directory_path : String = base_exe_path.get_base_dir() + "/"
	
	var zip_path : String = directory_path + "zip_store/"
	var crc32_table_dir : String = directory_path + "crc32_maps/"
	
	var fetcher_store : String = directory_path + "github_fetcher_store/"
	var fetcher_icon_path : String = fetcher_store + "icons/"
	
	var changelogs_dir : String = directory_path + "changelogs/"
	
	var compiled_topic_file : String = fetcher_store + "compiled_topic_store.json"
	var manifest_store_file : String = directory_path + "zip_data.json"
	
	var header_arr : PoolStringArray = PoolStringArray()
	
	var mod_name_refs : Dictionary = Dictionary()
	
	var zip_lib : NativeScript = create_library(exe_path)
	
	func run() -> void:
		var args : PoolStringArray = OS.get_cmdline_args()
		for i in args:
			args.remove(0)
			if i == "--":
				break
			
		var access_token : String = args[0]
		if access_token:
			header_arr.append("Authorization: token " + access_token)
		init_dirs()
		
		yield(fetch_topic_pages(),"completed")
		
		yield(fetch_mod_update_data(),"completed")
		
		kill()
	
	func init_dirs() -> void:
		print("WORKING DIR: ",directory_path)
		
		if not dir.dir_exists(zip_path):
			dir.make_dir_recursive(zip_path)
		
		if not dir.dir_exists(fetcher_store):
			dir.make_dir_recursive(fetcher_store)
		
		if not dir.dir_exists(fetcher_icon_path):
			dir.make_dir_recursive(fetcher_icon_path)
		
		if not dir.dir_exists(changelogs_dir):
			dir.make_dir_recursive(changelogs_dir)
		
		if not dir.dir_exists(crc32_table_dir):
			dir.make_dir_recursive(crc32_table_dir)
		
		if not file.file_exists(compiled_topic_file):
			file.open(compiled_topic_file,File.WRITE)
			file.store_string("{}")
			file.close()
	
	const ver_string_format = "%s.%s.%s"
	const SUPPORTED_DRIVER_DIRS = PoolStringArray([
		"HEVLIB_EQUIPMENT_DRIVER_TAGS",
		"HEVLIB_MENU",
		"HEVLIB_MINERAL_DRIVER_TAGS",
		"HEVLIB_DRIVERS",
	])
	var all_mod_data : Dictionary = Dictionary()
	var changelog_refs : Dictionary = Dictionary()
	func fetch_mod_update_data():
		file.open(manifest_store_file,File.READ)
		all_mod_data = JSON.parse(file.get_as_text()).result
		file.close()
		
		var already_linked_mod_ids : PoolStringArray = PoolStringArray(download_urls.keys())
		
		for mod_id in all_mod_data.keys():
			var mod_data : Dictionary = all_mod_data[mod_id]
			var manifest_url : String = mod_data["manifest_url"]
			print("fetching %s @ %s" % [mod_id,manifest_url])
			
			var zip_dir : String = zip_path + mod_id + "/"
			
			var manifest_fetch : Array = yield(fetch_chunk(manifest_url),"completed")
			if is_successful(manifest_fetch):
				var manifest : Dictionary = parse_manifest(manifest_fetch[3].get_string_from_utf8())
				var new_ver_arr : PoolIntArray = manifest.version
				
				var changelog_path : String = manifest.changelog_path
				if changelog_path:
					changelog_refs[mod_id] = changelog_path
				
				var zip_file_name : String = mod_data.get("file_name","file.zip")
				
				var curver_major : int = int(mod_data.get("major",0))
				var curver_minor : int = int(mod_data.get("minor",0))
				var curver_bugfix : int = int(mod_data.get("bugfix",0))
				var oldver : String = ver_string_format % [curver_major,curver_minor,curver_bugfix]
				
				var newver_major : int = new_ver_arr[0]
				var newver_minor : int = new_ver_arr[1]
				var newver_bugfix : int = new_ver_arr[2]
				
				var cur_ver_arr : PoolIntArray = PoolIntArray([curver_major,curver_minor,curver_bugfix])
				
				var latest_zip_file : String = zip_dir + zip_file_name
				
				var do_update : bool = false
				
				if not dir.dir_exists(zip_dir):
					dir.make_dir_recursive(zip_dir)
					printerr("mod zip store doesn't exist, ensuring update: ",zip_dir)
					do_update = true
				elif cur_ver_arr != new_ver_arr and compare_version_arrays(new_ver_arr,cur_ver_arr):
					do_update = true
				elif not file.file_exists(latest_zip_file):
					printerr("mod version file doesn't exist, ensuring update: ",latest_zip_file)
					do_update = true
				var zip : Reference = zip_lib.new()
				if zip.open_read(latest_zip_file) == OK:
					var list : PoolStringArray = zip.list_files()
					var op_ctr : int = 1 if do_update else 0
					for fn in list:
						var tf : String = fn.get_file()
						var this_filename : String = tf.to_lower()
						if not do_update and this_filename.get_extension() == "manifest" and this_filename.begins_with("mod"):
							var m2 : Dictionary = parse_manifest(zip.read_file_as_string(fn))
							var this_version : PoolIntArray = m2.version
							if cur_ver_arr != this_version and compare_version_arrays(cur_ver_arr,this_version):
								do_update = true
								op_ctr += 1
						if tf.get_basename() == "REPLACE_TRANSLATIONS" and this_filename.get_extension().to_lower() == "gd":
							if fn.get_slice("/",1) in SUPPORTED_DRIVER_DIRS:
								load_tl(zip.read_file_as_string(fn).replace("\r",""),zip)
						if op_ctr > 1:
							break
				zip.close()
				if do_update:
					print("Out of date, fetching new version for ", mod_id)
					mod_data["major"] = newver_major
					mod_data["minor"] = newver_minor
					mod_data["bugfix"] = newver_bugfix
					
					var newver : String = ver_string_format % [newver_major,newver_minor,newver_bugfix]
					var github_url : String = mod_data["github_url"].rstrip("/").replace("https://github.com/","https://api.github.com/repos/")
					if not github_url.ends_with("/releases"):
						github_url = github_url + "/releases"
					
					print("updating %s [v%s] from %s" % [manifest_url,newver,github_url])
					var api_fetch : Array = yield(fetch_chunk(github_url),"completed")
					if is_successful(api_fetch):
						var data : Array = JSON.parse(api_fetch[3].get_string_from_utf8()).result
						var download_url : String = ""
						for n in data:
							if checkIfAcceptable(n):
								for asset in n["assets"]:
									download_url = asset["browser_download_url"]
									break
								if download_url:
									break
						if download_url:
							var zipname : String = download_url.get_file()
							if mod_id in already_linked_mod_ids:
								zipname = download_urls[mod_id].get_file()
							mod_data["file_name"] = zipname
							var zip_file : String = zip_dir + zipname
							print("downloading mod zip from %s to %s " % [download_url,zip_file])
							download_chunk(download_url,zip_file,mod_id,false)
					else:
						kill("failed to fetch mod info for " + github_url)
			else:
				kill("failed to fetch manifest " + manifest_url)
			
			var thisZipfileName : String = mod_data["file_name"]
			var zip_dl_url : String = "https://github.com/rwqfsfasxc100/dv_update_database/raw/refs/heads/main/zip_store/%s/%s" % [mod_id,thisZipfileName]
			mod_data["download_url"] = zip_dl_url
			download_urls[mod_id] = zip_dl_url
			var mod_name : String = TranslationServer.translate(mod_name_refs.get(mod_id,thisZipfileName.get_basename()))
			mod_data["name"] = mod_name
			mod_data["display"] = "%s (%s)" % [mod_name,mod_id]
	
	func load_tl(string : String,zip : Reference):
		var gd : GDScript = GDScript.new()
		gd.set_source_code(string)
		gd.reload()
		var translations : Dictionary = gd.get_script_constant_map().get("TRANSLATIONS",Dictionary())
		translations.erase("master_locale")
		
		if "file" in translations:
			var tlFiles : Dictionary = translations["file"]
			for tl in tlFiles.keys():
				var d = tlFiles[tl]
				var delim : String = "|"
				if d is String:
					delim = d
				elif d is Dictionary:
					delim = d.get("string",delim)
				
				var dict : Dictionary = translation_file_to_dictionary(zip.read_file_as_string(tl.trim_prefix("res://")).replace("\r",""),delim)
				for lang in dict:
					if not lang in translations:
						translations[lang] = Dictionary()
					translations[lang].merge(dict[lang],true)
			translations.erase("file")
		var lang_keys : PoolStringArray = PoolStringArray(translations.keys())
		var target_lang : String = "en" if "en" in lang_keys else lang_keys[0]
		var tl : Translation = Translation.new()
		tl.locale = target_lang
		var lang : Dictionary = translations[target_lang]
		for t in lang.keys():
			var v = lang[t]
			if v is String:
				tl.add_message(t,v.c_unescape())
			elif v is Dictionary:
				tl.add_message(t,v.string.c_unescape())
		TranslationServer.add_translation(tl)
		
	
	func translation_file_to_dictionary(text : String, delimiter : String = "|") -> Dictionary:
		var dictionary : Dictionary = Dictionary()
		var lines : PoolStringArray = text.replace("\r","").split("\n")
		
		var lang_data : String = lines[0]
		var language_lines : PoolStringArray = lang_data.split(delimiter)
		if not language_lines[0] == "locale":
			return Dictionary()
		if language_lines.size() < 2:
			return Dictionary()
		var languages : Array = Array()
		var lsize : int = language_lines.size()
		var lindex : int = 1
		while lindex < lsize:
			languages.append(language_lines[lindex])
			lindex += 1
		
		for lang in languages:
			dictionary[lang] = Dictionary()
		var translation_count : int = 0
		var size : int = lines.size()
		var index : int = 1
		while index < size:
			var line : String = lines[index]
			if not line:
				index += 1
				continue
			if line.begins_with("#"):
				continue
			var line_split : PoolStringArray = line.split(delimiter)
			var split_size : int = line_split.size()
			var lang_size : int = languages.size()
			if split_size > 2:
				var i : int = 0
				while i < split_size:
					if line_split[i].ends_with("\\") and i < split_size:
						line_split[i] = line_split[i].rstrip("\\") + delimiter + line_split[i + 1]
						line_split.remove(i + 1)
						split_size -= 1
					i += 1
			if split_size == 1:
				index += 1
				continue
			if split_size - 1 < lang_size:
				index += 1
				continue
			var translation_string : String = line_split[0]
			var tlindex : int = 0
			while tlindex < lang_size:
				var lang : String = languages[tlindex]
				dictionary[lang][translation_string] = line_split[tlindex + 1]
				tlindex += 1
			index += 1
			translation_count += 1
		return dictionary
	
	static func checkIfAcceptable(n : Dictionary):
		return not n["draft"]
	
	func parse_manifest(txt : String) -> Dictionary:
		var manifest : ConfigFile = ConfigFile.new()
		manifest.parse(txt)
		var out : Dictionary = {
			"name":manifest.get_value("mod_information","name",""),
			"mod_id":manifest.get_value("mod_information","id",""),
			"version":PoolIntArray([int(manifest.get_value("version","version_major",0)),int(manifest.get_value("version","version_minor",0)),int(manifest.get_value("version","version_bugfix",0))]),
			"changelog_path":manifest.get_value("manifest_definitions","changelog_path","")
		}
		mod_name_refs[out.name] = out.mod_id
		return out
	
	static func compare_versions(primary_major : int,primary_minor : int,primary_bugfix : int, compare_major : int, compare_minor : int, compare_bugfix : int,invert : bool = false) -> bool:
		if invert:
			if primary_major > compare_major:
				return false
			elif primary_major == compare_major:
				if primary_minor > compare_minor:
					return false
				elif primary_minor == compare_minor:
					if primary_bugfix >= compare_bugfix:
						return false
			return true
		else:
			if primary_major < compare_major:
				return false
			elif primary_major == compare_major:
				if primary_minor < compare_minor:
					return false
				elif primary_minor == compare_minor:
					if primary_bugfix < compare_bugfix:
						return false
			return true
	
	static func compare_version_arrays(primary : PoolIntArray, compare : PoolIntArray,invert : bool = false) -> bool:
		if primary.size() < 3 or compare.size() < 3:
			return false
		var primary_major : int = primary[0]
		var primary_minor : int = primary[1]
		var primary_bugfix : int = primary[2]
		var compare_major : int = compare[0]
		var compare_minor : int = compare[1]
		var compare_bugfix : int = compare[2]
		return compare_versions(primary_major,primary_minor,primary_bugfix, compare_major, compare_minor, compare_bugfix,invert)
	
	func fetch_topic_pages():
		var initial_url : String = topic_url % [page_size,1]
		print("Getting initial topic page @ ",initial_url)
		
		var response : Array = yield(fetch_chunk(initial_url),"completed")
		if is_successful(response):
			print("Fetched initial topic data")
			var tdd : Dictionary = JSON.parse(response[3].get_string_from_utf8()).result
			var topic_data : Array = tdd.items
			topic_ctr = int(ceil(float(tdd.total_count) / page_size)) - 1
			if topic_ctr:
				request_topic_pages()
				yield(self,"extra_topic_fetch_complete")
				topic_data.append_array(topic_out)
				topic_out.clear()
			
			yield(process_topic_data(topic_data),"completed")
			
		else:
			kill("Initial topic fetch failed")
	
	var fetching_for_mod_details : int = 0
	
	const details_url = "https://raw.githubusercontent.com/%s/refs/heads/%s/MOD_DETAILS.txt"
	func process_topic_data(topic_data : Array):
		file.open(compiled_topic_file,File.READ)
		var current_topic_data : Dictionary = JSON.parse(file.get_as_text()).result
		file.close()
		
		fetching_for_mod_details = topic_data.size()
		for t in fetching_for_mod_details:
			process_mod_details_entry(topic_data.pop_back(), current_topic_data)
		yield(self,"mod_details_finished")
		file.open(compiled_topic_file,File.WRITE)
		file.store_string(JSON.print(current_topic_data,"\t"))
		file.close()
	
	signal mod_details_finished()
	
	func process_mod_details_entry(entry : Dictionary, current_topic_data : Dictionary):
		var entry_name : String = entry.full_name
		var mod_details_url : String = details_url % [entry_name,entry.default_branch]
		
		var rmd : Array = yield(fetch_chunk(mod_details_url),"completed")
		if is_successful(rmd):
			var formatted_details : Dictionary = get_mod_details_from_text(rmd[3].get_string_from_utf8().replace("\r",""))
			var mod_id : String = formatted_details["header_data"].get("MOD_ID","")
			if mod_id:
				var release_download : String = "https://api.github.com/repos/%s/releases" % entry_name
				
				var rrd : Array = yield(fetch_chunk(release_download),"completed")
				if is_successful(rrd):
					var release_fetch : Dictionary = JSON.parse(rrd[3].get_string_from_utf8()).result[0]["assets"][0]
					
					var entry_owner : Dictionary = entry.owner
					var custom_filename : String = formatted_details["header_data"].get("MOD_ZIP_NAME","")
					
					var zip_name : String = custom_filename if custom_filename else release_fetch.name
					
					if not "AUTHOR" in formatted_details["header_data"]:
						formatted_details["header_data"]["AUTHOR"] = entry_owner.get("login","")
					
					var avatar_url : String = entry_owner.get("avatar_url","")
					
					var icon_url : String = formatted_details["header_data"].get("MOD_ICON",avatar_url)
					if not icon_url:
						icon_url = avatar_url
					
					if not mod_id in current_topic_data:
						current_topic_data[mod_id] = Dictionary()
					
					var icon_filepath : String = fetcher_icon_path + mod_id + ".png"
					
					if icon_url:
						download_chunk(icon_url,icon_filepath,"",true)
					else:
						icon_filepath = ""
						printerr("ERROR: MISSING ICON FOR " + mod_id)
					
					current_topic_data[mod_id]["formatted"] = formatted_details
					if icon_url:
						current_topic_data[mod_id]["icon_path"] = "https://raw.githubusercontent.com/rwqfsfasxc100/dv_update_database/refs/heads/main/github_fetcher_store/icons/" + mod_id + ".png"
					else:
						current_topic_data[mod_id]["icon_path"] = ""
					var mod_zip_dl_url : String = "https://github.com/rwqfsfasxc100/dv_update_database/raw/refs/heads/main/zip_store/%s/%s" % [mod_id,zip_name]
					current_topic_data[mod_id]["zip_filename"] = mod_zip_dl_url
					download_urls[mod_id] = mod_zip_dl_url
					print("Finished building topic for [",mod_id,"]")
				else:
					kill("Couldn't fetch latest release at: " + release_download)
		else:
			printerr("Couldn't fetch MOD_DETAILS.txt for [",entry_name,"]")
		fetching_for_mod_details -= 1
		if fetching_for_mod_details < 1:
			emit_signal("mod_details_finished")
	
	static func get_mod_details_from_text(text : String) -> Dictionary:
		var data : Dictionary = {"header_data":Dictionary(),"readme":""}
		var desc : String = ""
		for ln in text.split("\n"):
			var line : String = ln.strip_edges()
			if line.begins_with(";"):
				var lsplit : PoolStringArray = line.trim_prefix(";").split("|")
				if lsplit.size() == 2:
					data["header_data"][lsplit[0]] = lsplit[1]
			else:
				desc += line + "\n"
		data["readme"] = desc
		return data
	
	var download_zip : Reference = zip_lib.new()
	
	func download_chunk(url : String, file_path : String, mod_id : String = "", is_image : bool = false):
		var fn : String = file_path.get_file()
		print("Downloading ",fn)
		var http : HTTPRequest = HTTPRequest.new()
		add_child(http)
		http.download_file = file_path
		http.request(url, header_arr)
		http.connect("tree_exited",self,"check_for_exit")
		yield(http,"request_completed")
		print("Finished downloading ",fn)
		if mod_id:
			var mod_dict : Dictionary = all_mod_data[mod_id]
			mod_dict["sha256"] = file.get_sha256(file_path)
			file.open(file_path,File.READ)
			mod_dict["size"] = file.get_len()
			file.close()
			mod_dict["changelog_url"] = ""
			var grab_changelogs : bool = mod_id in changelog_refs.keys()
			download_zip.open_read(file_path)
			var list : PoolStringArray = download_zip.list_files()
			var crc32_map : Dictionary = download_zip.get_crc32_map()
			recursive_delete(crc32_table_dir + mod_id + "/")
			var scriptful_crc32 : int = 0
			for fr in list:
				if grab_changelogs:
					var this_filename : String = fr.get_file().to_lower()
					if this_filename.get_extension() == "manifest" and this_filename.begins_with("mod"):
						file.open(changelogs_dir + mod_id + ".json",File.WRITE)
						file.store_string(var2str(parse_changelogs(download_zip.read_file_as_string(fr.get_base_dir().plus_file(changelog_refs[mod_id])).replace("\r",""))))
						file.close()
						mod_dict["changelog_url"] = "https://raw.githubusercontent.com/rwqfsfasxc100/dv_update_database/refs/heads/main/changelogs/%s.json" % mod_id
						print("Writing latest changelogs for mod ", mod_id)
				var this_crc32 : int = crc32_map[fr]
				make_hlz_ref_file(fr, download_zip.read_file(fr), this_crc32, mod_id)
				scriptful_crc32 = (scriptful_crc32 + this_crc32) & 0xFFFFFFFF
			download_zip.close()
			file.open(crc32_table_dir + mod_id + ".crc32map",File.WRITE)
			file.store_buffer(var2bytes(crc32_map))
			file.close()
			mod_dict["crc32_map"] = "https://raw.githubusercontent.com/rwqfsfasxc100/dv_update_database/refs/heads/main/crc32_maps/%s.crc32map" % mod_id
			mod_dict["script_hash"] = scriptful_crc32
		elif is_image:
			load_png(file_path)
		http.queue_free()
	
	func recursive_delete(path : String):
		if not dir.open(path) == OK:
			return
		if not path.ends_with("/"):
			path += "/"
		var filesForDeletion : PoolStringArray = PoolStringArray()
		var foldersForDeletion : PoolStringArray = PoolStringArray()
		for entry in PoolStringArray(fetch_folder_files(path)):
			if entry.ends_with("/"):
				foldersForDeletion.append(entry)
			else:
				filesForDeletion.append(entry)
		for f in filesForDeletion:
			dir.remove(f.split("/")[-1])
		for folder in foldersForDeletion:
			recursive_delete(folder)
		dir.remove(path)
	
	func fetch_folder_files(folder : String) -> PoolStringArray:
		var fileList : PoolStringArray = PoolStringArray()
		if not folder.ends_with("/"):
			folder += "/"
		var directory : Directory = Directory.new()
		if not directory.dir_exists(folder) or (directory.open(folder) + directory.list_dir_begin(true)):
			return PoolStringArray()
		while true:
			var fileName : String = directory.get_next()
			if not (fileName.ends_with("/") or fileName == "." or fileName == ".."):
				if not fileName:
					break
				if directory.current_is_dir():
					fileName += "/"
				fileList.append(folder + fileName)
		return fileList
	
	func make_hlz_ref_file(file_path : String, bytes : PoolByteArray, crc32 : int, mod_id : String):
		var disk_file_path : String = crc32_table_dir + mod_id + "/" + file_path + ".hlz"
		if file_path.ends_with("/"):
			dir.make_dir_recursive(disk_file_path)
			return
		var salt : PoolByteArray = PoolByteArray([crc32 & 0xFF,(crc32 >> 8) & 0xFF,(crc32 >> 16) & 0xFF,(crc32 >> 24) & 0xFF])
		salt.resize(67)
		var pathlen : int = int(min(63,file_path.length()))
		for i in pathlen:
			salt[i + 4] = ord(file_path[i]) & 0xFF
		for i in (63 - pathlen):
			salt[pathlen + 4 + i] = 0
		var stream : StreamPeerBuffer = StreamPeerBuffer.new()
		stream.put_data(salt)
		var toBytes : PoolByteArray = var2bytes(bytes)
		stream.put_64(toBytes.size())
		var forCmp : PoolByteArray = toBytes.compress(1)
		stream.put_64(forCmp.size())
		stream.put_data(forCmp)
		dir.make_dir_recursive(disk_file_path.get_base_dir())
		file.open(disk_file_path,File.WRITE)
		file.store_buffer(stream.data_array)
		file.close()
	
	static func parse_changelogs(text : String):
		var cv : Dictionary = Dictionary()
		var ctr : int = 0
		var lastVer : String = ""
		for line in text.split("\n"):
			var noedge : String = line.strip_edges()
			if noedge.begins_with(";"):
				continue
			if noedge.begins_with("[") and noedge.ends_with("]"):
				if ctr > 4:
					break
				var version : String = noedge.substr(1,noedge.length() - 2)
				if not version in cv:
					lastVer = version
					cv[version] = Dictionary()
				else:
					lastVer = ""
				ctr += 1
				continue
			if lastVer and noedge:
				var index : String = noedge.split("=")[0]
				var entry : String = noedge.substr(index.length() + 1)
				if entry.begins_with("\""):
					entry = entry.substr(1)
					if entry.ends_with("\""):
						entry = entry.substr(0,entry.length() - 1)
				cv[lastVer][index] = entry
		
		
		return cv
	
	func fetch_chunk(url : String):
		print("Fetching ",url)
		var http : HTTPRequest = HTTPRequest.new()
		add_child(http)
		http.request(url,header_arr)
		http.connect("tree_exited",self,"check_for_exit")
		var out : Array = yield(http,"request_completed")
		http.queue_free()
		return out
	
	func is_successful(response : Array):
		var error : int = response[0]
		var code : int = response[1]
		return error == OK and code >= HTTPClient.RESPONSE_OK and code < 298
	
	const topic_url = "https://api.github.com/search/repositories?q=topic:delta-v-rings-of-saturn&per_page=%d&page=%d"
	
	const STEX_HEADER = PoolByteArray([0x47, 0x44, 0x53, 0x54])
	const PNG_HEADER = PoolByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	const BMP_HEADER = PoolByteArray([0x42, 0x4D])
	const JPG_HEADERS = [PoolByteArray([0xFF, 0xD8, 0xFF, 0xDB]),PoolByteArray([0xFF, 0xD8, 0xFF, 0xE0]),PoolByteArray([0xFF, 0xD8, 0xFF, 0xE1]),PoolByteArray([0xFF, 0xD8, 0xFF, 0xEE])]
	const WEBP_HEADERS = [PoolByteArray([0x42, 0x49, 0x46, 0x46]),PoolByteArray([0x57, 0x45, 0x42, 0x50])]
	
	static func load_png(path : String,fallback : Image = null):
		var file : File = File.new()
		if not file.file_exists(path):
			return
		file.open(path, File.READ)
		var header : PoolByteArray = file.get_buffer(12)
		if header.subarray(0,7) == PNG_HEADER:
			return
		file.seek(0)
		if header.subarray(0,3) == STEX_HEADER:
			file.close()
			var stex : StreamTexture = StreamTexture.new()
			stex.load_path = path
			var img : Image = stex.get_data()
			img.save_png(path)
		else:
			var img : Image = Image.new()
			var loaded : bool = false
			if header.subarray(0,3) in JPG_HEADERS:
				loaded = img.load_jpg_from_buffer(file.get_buffer(file.get_len())) == OK
			elif header.subarray(0,1) == BMP_HEADER:
				loaded = img.load_bmp_from_buffer(file.get_buffer(file.get_len())) == OK
			elif header.subarray(0,3) == WEBP_HEADERS[0] and header.subarray(8,11) == WEBP_HEADERS[1]:
				loaded = img.load_webp_from_buffer(file.get_buffer(file.get_len())) == OK
			file.close()
			if loaded:
				img.save_png(path)
	
	func request_topic_pages():
		for page_num in topic_ctr:
			page_num += 2
			var url : String = topic_url % [page_size,page_num]
			print("Getting topic page ", page_num, " @ ",url)
			topic_request_completed(yield(fetch_chunk(url),"completed"))
	
	var topic_ctr : int = 0
	var topic_out : Array = Array()
	signal extra_topic_fetch_complete()
	func topic_request_completed(response : Array) -> void:
		topic_ctr -= 1
		if is_successful(response):
			var data : Dictionary = JSON.parse(response[3].get_string_from_utf8()).result
			topic_out.append_array(data.items)
			print("Topic part fetched successfully; ",data.size()," entries found")
		else:
			kill("Topic part failed to fetch")
		if topic_ctr < 1:
			topic_ctr = 0
			emit_signal("extra_topic_fetch_complete")
	
	func create_library(exePath : String) -> NativeScript:
		var lib_config : ConfigFile = ConfigFile.new()
		lib_config.set_value("general","singleton",false)
		lib_config.set_value("general","load_once",true)
		lib_config.set_value("general","symbol_prefix","godot_")
		lib_config.set_value("general","singleton",false)
		var os_name : String = OS.get_name().to_lower()
		print("Building lib for OS [",os_name,"]")
		match os_name:
			"windows":
				lib_config.set_value("entry","Windows.64",exePath + "miniz.dll")
				lib_config.set_value("dependencies","Windows.64",Array())
			"x11":
				lib_config.set_value("entry","X11.64",exePath + "libminiz.so")
				lib_config.set_value("dependencies","X11.64",Array())
			"server":
				lib_config.set_value("entry","Server.64",exePath + "libminiz.so")
				lib_config.set_value("dependencies","Server.64",Array())
			_:
				printerr("UNEXPECTED ERR: OS [",os_name,"] IS NOT SET UP!")
		
		var lib : GDNativeLibrary = GDNativeLibrary.new()
		lib.set_config_file(lib_config)
		
		var nt : NativeScript = NativeScript.new()
		nt.set_class_name("MINIZ")
		nt.resource_name = "MINIZ"
		nt.set_library(lib)
		
		return nt
	
	var exiting : bool = false
	signal can_now_exit
	
	func check_for_exit():
		if exiting:
			var cc : int = get_child_count()
			print("Finished download before exit, ",cc," downloads remain...")
			if cc < 1:
				emit_signal("can_now_exit")
	
	func kill(message : String = ""):
		exiting = true
		if message:
			printerr("PROCESS KILLED: ",message)
			tree.call_deferred("quit",1)
		if get_child_count():
			print("Unfinished downloads, waiting on ",get_child_count()," files")
			yield(self,"can_now_exit")
		file.open(manifest_store_file,File.WRITE)
		file.store_string(JSON.print(all_mod_data,"\t"))
		file.close()
		print("!!!   FINISHED IN [%d]   !!!" % OS.get_ticks_msec())
		tree.call_deferred("quit",0)
