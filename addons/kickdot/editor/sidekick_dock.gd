@tool
## Editor dock for assembling Sidekick characters. Mirrors the Unity tool's layout:
## red hero banner, five tabs (Presets / Parts / Body / Colors / Options), foldout
## sections with ✕/◀/▶/🎲 preset rows, and Load / Save / Export buttons.
extends VBoxContainer

const TITLE_IMAGE := "res://addons/kickdot/editor/kickdot_title.svg"
const RANDOM_IMAGE := "res://addons/kickdot/editor/kickdot_dice.svg"
const BANNER_COLOR := Color("d12233")
const SKUnitypackageImporter := preload("res://addons/kickdot/editor/sk_unitypackage_importer.gd")
const SKPackageDownloader := preload("res://addons/kickdot/editor/sk_package_downloader.gd")
const SKSqliteInstaller := preload("res://addons/kickdot/editor/sk_sqlite_installer.gd")
const SKRetargetSetup := preload("res://addons/kickdot/editor/sk_retarget_setup.gd")

var _database := SKDatabase.new()
var _library := SKPartLibrary.new()
var _recipe := SKRecipe.new()
## Recipe parts whose meshes aren't in the project (pack not imported). They can't be
## offered in the pickers, so they are carried separately through _current_recipe -
## a load -> edit -> save round-trip must never silently drop them.
var _missing_parts: Array[Dictionary] = []

var _tabs: TabContainer
var _species_options: OptionButton
var _species_options_parts: OptionButton   # synced mirror on the Parts tab
var _filter_list: HFlowContainer
var _filter_checks: Dictionary = {}    # filter term (String) -> CheckBox
var _outfit_list: HFlowContainer
var _outfit_checks: Dictionary = {}    # outfit display name (String) -> CheckBox
var _part_outfit_term: Dictionary = {} # part name (String) -> outfit display name
var _icon_cache: Dictionary = {}       # cache key (String) -> ImageTexture or null
var _color_panel: VBoxContainer
var _color_panel_dirty := true
var _custom_colors: Dictionary = {}    # property id (int) -> Color, edits layered over presets
var _species_part_names: Dictionary = {}  # parts allowed for the selected species ({} = no filter)
var _switching_species := false  # a species change drops filtered-out equipped parts
var _color_scope_options: OptionButton
var _color_scope: int = SKEnums.ColorScope.ALL_PARTS

const ICON_SIZE := 24


## Decodes and caches a DB thumbnail blob as a small icon texture (null when absent).
func _blob_icon(cache_key: String, blob: PackedByteArray) -> ImageTexture:
	if _icon_cache.has(cache_key):
		return _icon_cache[cache_key]
	var icon: ImageTexture = null
	if not blob.is_empty():
		var image := Image.new()
		if image.load_png_from_buffer(blob) == OK:
			image.resize(ICON_SIZE, ICON_SIZE, Image.INTERPOLATE_LANCZOS)
			icon = ImageTexture.create_from_image(image)
	_icon_cache[cache_key] = icon
	return icon
var _preset_pickers: Dictionary = {}   # PartGroup -> OptionButton
var _part_pickers: Dictionary = {}     # PartType -> OptionButton
var _part_locks: Dictionary = {}       # PartType -> bool; locked slots survive randomize/presets
var _lock_warning: Label
var _body_shape_picker: OptionButton
var _color_pickers: Dictionary = {}    # ColorGroup -> OptionButton
var _body_type_slider: HSlider
var _body_size_slider: HSlider
var _muscle_slider: HSlider
var _status: Label
var _model_picker: EditorResourcePicker
var _material_picker: EditorResourcePicker
var _anim_picker: EditorResourcePicker
var _parts_count_label: Label
var _asset_root_edit: LineEdit
var _setup_panel: Control       # first-run "no assets" panel shown instead of the tabs
var _setup_import_button: Button
var _setup_download_button: Button
var _sqlite_button: Button
var _sqlite_ok_label: Label
var _download_ok_label: Label
var _release_label: Label
var _bottom: VBoxContainer
var _importer: SKUnitypackageImporter = null   # non-null while an import runs
var _downloader: SKPackageDownloader = null    # non-null while a download runs
var _sqlite_installer: SKSqliteInstaller = null  # non-null while installing godot-sqlite
var _import_popup: PopupPanel
var _import_bar: ProgressBar
var _import_msg: Label

## Live editing: the SidekickCharacter node the dock is bound to. Every change in the
## dock applies to it (debounced) instead of requiring a rebuild button press.
var _bound: SidekickCharacter = null
var _apply_pending := false
var _rebuild_pending := false
var _binding := false   # true while populating the UI from a bound node


func _bound_valid() -> bool:
	return _bound != null and is_instance_valid(_bound) and _bound.is_inside_tree()


## Autowrap labels need a width floor: with a free minimum width, Godot computes their
## minimum HEIGHT for a one-character-wide worst case (e.g. 6000+ px for a paragraph),
## which inflates the dock's minimum size and pushes the other editor docks off screen.
static func _autowrap(label: Label) -> Label:
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(240, 0)
	return label


## Green "this setup step is complete" label, hidden until refresh() confirms it.
static func _step_done_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.visible = false
	label.add_theme_color_override("font_color", Color(0.45, 0.85, 0.45))
	return _autowrap(label)

## Color groups shown as preset rows on the Presets tab (matches the Unity tool).
const _PRESET_COLOR_GROUPS: Array = [
	SKEnums.ColorGroup.SPECIES, SKEnums.ColorGroup.OUTFITS,
	SKEnums.ColorGroup.ATTACHMENTS, SKEnums.ColorGroup.MATERIALS,
]


func _ready() -> void:
	_build_ui()
	refresh()
	if Engine.is_editor_hint():
		EditorInterface.get_selection().selection_changed.connect(_on_selection_changed)


# ---------------------------------------------------------------- UI scaffold

func _build_ui() -> void:
	custom_minimum_size = Vector2(300, 0)
	add_theme_constant_override("separation", 0)

	# Red hero banner with the Sidekick logo.
	var banner := PanelContainer.new()
	var banner_style := StyleBoxFlat.new()
	banner_style.bg_color = BANNER_COLOR
	banner_style.content_margin_top = 8
	banner_style.content_margin_bottom = 8
	banner.add_theme_stylebox_override("panel", banner_style)
	if ResourceLoader.exists(TITLE_IMAGE):
		var hero := TextureRect.new()
		hero.texture = load(TITLE_IMAGE)
		hero.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		hero.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		hero.custom_minimum_size = Vector2(0, 90)
		banner.add_child(hero)
	add_child(banner)

	# First-run panel: shown instead of the tabs while no Sidekick assets are in the
	# project, so new users land directly on the .unitypackage import workflow.
	var setup_margin := MarginContainer.new()
	setup_margin.visible = false
	setup_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for margin in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		setup_margin.add_theme_constant_override(margin, 12)
	var setup_box := VBoxContainer.new()
	setup_box.add_theme_constant_override("separation", 10)
	var setup_intro := Label.new()
	setup_intro.text = "No Sidekick assets found. Setup takes three steps."
	setup_box.add_child(_autowrap(setup_intro))

	var step1_text := Label.new()
	step1_text.text = "1.  Install the SQLite extension (needed to read the Sidekick database)."
	setup_box.add_child(_autowrap(step1_text))
	_sqlite_button = Button.new()
	_sqlite_button.text = "Install SQLite Extension"
	_sqlite_button.pressed.connect(_on_install_sqlite_pressed)
	setup_box.add_child(_sqlite_button)
	_sqlite_ok_label = _step_done_label("✓  SQLite extension installed")
	setup_box.add_child(_sqlite_ok_label)

	var step2_text := Label.new()
	step2_text.text = "2.  Download the Synty base packages and database (free public releases)."
	setup_box.add_child(_autowrap(step2_text))
	_download_ok_label = _step_done_label("✓  Base packages and database installed")
	setup_box.add_child(_download_ok_label)
	_setup_download_button = Button.new()  # text/enabled state kept current by refresh()
	_setup_download_button.text = "Download Base Packages + Database"
	_setup_download_button.disabled = true
	_setup_download_button.pressed.connect(_on_download_packages_pressed)
	setup_box.add_child(_setup_download_button)

	var step3_text := Label.new()
	step3_text.text = "3.  Import your first content pack from the Synty Store (Starter, " + \
		"species, outfit .unitypackage files). More packs can be added any time from " + \
		"the Options tab."
	setup_box.add_child(_autowrap(step3_text))
	_setup_import_button = Button.new()
	_setup_import_button.text = "Import Unity Packages..."
	_setup_import_button.disabled = true  # refresh() enables it after step 2
	_setup_import_button.tooltip_text = "Run the previous steps first"
	_setup_import_button.pressed.connect(_on_import_packages_pressed)
	setup_box.add_child(_setup_import_button)
	setup_margin.add_child(setup_box)
	add_child(setup_margin)
	_setup_panel = setup_margin

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tabs)
	# Style AFTER add_child: outside the tree get_theme_stylebox() can't see the editor
	# theme and would bake the default theme's dark styleboxes over the editor's.
	_square_tab_corners(_tabs)

	_tabs.add_child(_build_presets_tab())
	_tabs.add_child(_build_parts_tab())
	_tabs.add_child(_build_body_tab())
	_tabs.add_child(_build_colors_tab())
	_tabs.add_child(_build_options_tab())
	_tabs.tab_changed.connect(func(_tab: int) -> void:
		if _color_panel_dirty and _tabs.get_current_tab_control().name == "Colors":
			_populate_color_panel()
	)

	# Global bottom buttons, shown on every tab like the Unity tool.
	var bottom := VBoxContainer.new()
	bottom.add_theme_constant_override("separation", 6)
	add_child(bottom)
	_bottom = bottom

	var file_row := HBoxContainer.new()
	file_row.add_theme_constant_override("separation", 8)
	var load_button := Button.new()
	load_button.text = "Load Character"
	load_button.tooltip_text = "Open a .sk character file (interchangeable with Unity's Sidekick tool) and apply it to the current character"
	load_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	load_button.pressed.connect(_on_load_recipe)
	file_row.add_child(load_button)
	var save_button := Button.new()
	save_button.text = "Save Character"
	save_button.tooltip_text = "Save the current character as a .sk file (interchangeable with Unity's Sidekick tool)"
	save_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save_button.pressed.connect(_on_save_recipe)
	file_row.add_child(save_button)
	bottom.add_child(file_row)

	var export_row := HBoxContainer.new()
	export_row.add_theme_constant_override("separation", 8)
	var export_button := Button.new()
	export_button.text = "Export as GLB"
	export_button.tooltip_text = "Export the current character as a .glb file with skeleton, blend shapes and baked material - for use in any engine or DCC tool"
	export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	export_button.pressed.connect(_on_export_glb)
	export_row.add_child(export_button)
	var bake_button := Button.new()
	bake_button.text = "Bake as Scene"
	bake_button.tooltip_text = "Save the current character as a plain Godot scene (.scn/.tscn) - a static snapshot with baked material that needs neither the Sidekick addon nor the database"
	bake_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bake_button.pressed.connect(_on_export_scene)
	export_row.add_child(bake_button)
	bottom.add_child(export_row)

	var new_button := Button.new()
	new_button.text = "New Character"
	new_button.tooltip_text = "Create a SidekickCharacter node in the scene; the character is then edited live"
	new_button.pressed.connect(_on_new_character)
	bottom.add_child(new_button)

	# Status stays outside _bottom: it must remain visible while the first-run
	# setup panel hides the tabs and buttons.
	_status = Label.new()
	add_child(_autowrap(_status))


func _build_presets_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Presets"
	var tab := VBoxContainer.new()
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(tab)

	# --- Select - Species
	var species_fold := _foldout_into(tab, "Select - Species")
	var species_row := HBoxContainer.new()
	species_row.add_child(_labeled("Species"))
	_species_options = OptionButton.new()
	_species_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_species_options.item_selected.connect(_on_species_selected)
	species_row.add_child(_species_options)
	species_fold.add_child(species_row)

	# --- Select - Preset Part Filter
	var filter_fold := _foldout_into(tab, "Select - Preset Part Filter")
	var select_buttons := HBoxContainer.new()
	var select_all := Button.new()
	select_all.text = "Select All"
	select_all.pressed.connect(_set_all_filters.bind(true))
	select_buttons.add_child(select_all)
	var select_none := Button.new()
	select_none.text = "Select None"
	select_none.pressed.connect(_set_all_filters.bind(false))
	select_buttons.add_child(select_none)
	filter_fold.add_child(select_buttons)
	_filter_list = HFlowContainer.new()
	_filter_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter_fold.add_child(_filter_list)

	# --- Randomize Character
	var random_fold := _foldout_into(tab, "Randomize Character")
	var random_button := Button.new()
	random_button.custom_minimum_size = Vector2(0, 44)
	random_button.tooltip_text = "Generate a character at the push of a button"
	random_button.pressed.connect(_on_randomize)
	# Icon sits next to the centered label (like the Unity button, which composes an
	# Image + Label); Button.icon can only pin the icon to the button edge.
	var content := CenterContainer.new()
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content_row := HBoxContainer.new()
	content_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ResourceLoader.exists(RANDOM_IMAGE):
		var dice := TextureRect.new()
		dice.texture = load(RANDOM_IMAGE)
		dice.custom_minimum_size = Vector2(20, 20)
		dice.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		dice.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		dice.mouse_filter = Control.MOUSE_FILTER_IGNORE
		content_row.add_child(dice)
	var random_label := Label.new()
	random_label.text = "Randomize Character"
	random_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_row.add_child(random_label)
	content.add_child(content_row)
	random_button.add_child(content)
	random_fold.add_child(random_button)
	_lock_warning = Label.new()
	_autowrap(_lock_warning)
	_lock_warning.visible = false
	random_fold.add_child(_lock_warning)

	# --- Presets: bold section headers, rows indented beneath them (Unity layout).
	var presets_fold := _foldout_into(tab, "Presets")

	presets_fold.add_child(_bold_label("Parts"))
	var parts_box := _indented_box(presets_fold)
	for group: int in SKEnums.PART_GROUP_NAMES:
		var picker := OptionButton.new()
		picker.item_selected.connect(_on_preset_picked.bind(group))
		_preset_pickers[group] = picker
		parts_box.add_child(_preset_row(SKEnums.PART_GROUP_NAMES[group], picker, true))

	presets_fold.add_child(_bold_label("Body"))
	var body_box := _indented_box(presets_fold)
	_body_shape_picker = OptionButton.new()
	_body_shape_picker.item_selected.connect(_on_body_shape_picked)
	body_box.add_child(_preset_row("Body Type", _body_shape_picker, false))

	presets_fold.add_child(_bold_label("Colors"))
	var colors_box := _indented_box(presets_fold)
	for group: int in _PRESET_COLOR_GROUPS:
		var picker := OptionButton.new()
		picker.item_selected.connect(func(_index: int) -> void: _schedule_apply(true))
		_color_pickers[group] = picker
		colors_box.add_child(_preset_row(SKEnums.COLOR_GROUP_NAMES[group], picker, false))

	return scroll


func _build_parts_tab() -> Control:
	var tab := ScrollContainer.new()
	tab.name = "Parts"
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_child(list)

	# Species (synced with the Presets tab dropdown, like Unity shows it on both).
	var species_fold := _foldout_into(list, "Select - Species")
	var species_row := HBoxContainer.new()
	species_row.add_child(_labeled("Species"))
	_species_options_parts = OptionButton.new()
	_species_options_parts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_species_options_parts.item_selected.connect(func(index: int) -> void:
		_species_options.select(index)
		_on_species_selected(index)
	)
	species_row.add_child(_species_options_parts)
	species_fold.add_child(species_row)

	# Outfit toggles narrow the part dropdowns (Unity's "Select - Outfit Filter").
	var outfits_fold := _foldout_into(list, "Select - Outfit Filter")
	var select_buttons := HBoxContainer.new()
	select_buttons.add_theme_constant_override("separation", 8)
	var select_all := Button.new()
	select_all.text = "Select All"
	select_all.pressed.connect(_set_all_outfits.bind(true))
	select_buttons.add_child(select_all)
	var select_none := Button.new()
	select_none.text = "Select None"
	select_none.pressed.connect(_set_all_outfits.bind(false))
	select_buttons.add_child(select_none)
	outfits_fold.add_child(select_buttons)
	_outfit_list = HFlowContainer.new()
	_outfit_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outfits_fold.add_child(_outfit_list)

	# One sub-foldout per part group, each with its own randomize button (Unity's
	# "Select - Parts" section).
	var parts_fold := _foldout_into(list, "Select - Parts")
	var groups_box := _indented_box(parts_fold)
	for group: int in SKEnums.PART_GROUP_NAMES:
		var group_box := _foldout_into(groups_box, SKEnums.PART_GROUP_NAMES[group])
		var randomize_button := Button.new()
		randomize_button.text = "Randomize %s" % SKEnums.PART_GROUP_NAMES[group]
		randomize_button.pressed.connect(_randomize_group_parts.bind(group))
		group_box.add_child(randomize_button)
		for type: int in SKEnums.PART_GROUP_TYPES[group]:
			var picker := OptionButton.new()
			picker.item_selected.connect(func(_index: int) -> void: _schedule_apply(true))
			_part_pickers[type] = picker
			group_box.add_child(_preset_row(SKEnums.part_type_name(type), picker, true, 170, type))
	return tab


func _set_all_outfits(enabled: bool) -> void:
	for check: CheckBox in _outfit_checks.values():
		check.set_pressed_no_signal(enabled)
	_populate_part_pickers()


## Randomizes every individual part slot in a group (Unity's "Randomize Head" etc.),
## leaving locked slots untouched.
func _randomize_group_parts(group: int) -> void:
	for type: int in SKEnums.PART_GROUP_TYPES.get(group, []):
		if not _is_locked(type):
			_randomize_picker(_part_pickers[type])


## Rebuilds the outfit filter pills from the database's outfit part filters, which
## carry the user-readable names ("Fantasy - Knights"). Only outfits with at least
## one part in the project are shown; parts not linked to any outfit filter (the
## base species parts) are never filtered out.
func _populate_outfit_filters() -> void:
	for child in _outfit_list.get_children():
		child.queue_free()
	_outfit_checks.clear()
	_part_outfit_term.clear()
	if not _database.is_open():
		return
	var available_terms := {}
	for link in _database.get_outfit_filter_links():
		var part_name := str(link.part_name)
		var term := str(link.term).strip_edges()
		_part_outfit_term[part_name] = term
		if _library.has_part(part_name):
			available_terms[term] = true
	var terms: Array = available_terms.keys()
	terms.sort()
	for term: String in terms:
		var pill := _make_filter_pill(term, func(_on: bool) -> void: _populate_part_pickers())
		_outfit_list.add_child(pill.panel)
		_outfit_checks[term] = pill.check


func _outfit_enabled(part_name: String) -> bool:
	var term = _part_outfit_term.get(part_name)
	if term == null:
		return true
	var check: CheckBox = _outfit_checks.get(term)
	return check == null or check.button_pressed


## Wrap slot automation (Unity behavior): a Torso part flagged uses_wrap enables the
## Wrap slot and auto-picks a wrap (the under-clothing layer that stops skin clipping
## through open outfits); other torsos disable and clear it.
## mutate_selection=false only refreshes the enabled state - used while restoring a
## stored character, where auto-picking would alter the state being restored.
func _update_wrap_state(mutate_selection: bool = true) -> void:
	if not _database.is_open():
		return
	var torso_picker: OptionButton = _part_pickers[SKEnums.PartType.TORSO]
	var wrap_picker: OptionButton = _part_pickers[SKEnums.PartType.WRAP]
	var requires := false
	if torso_picker.selected > 0:
		var part := _database.get_part_by_name(torso_picker.get_item_text(torso_picker.selected))
		requires = int(part.get("uses_wrap", 0)) == 1
	# The enable/disable-and-clear automation is unconditional (a wrap under a torso
	# that doesn't use one clips through it); a lock only stops the automation from
	# picking a wrap on the user's behalf.
	wrap_picker.disabled = not requires
	if not mutate_selection:
		return
	if requires:
		if wrap_picker.selected <= 0 and wrap_picker.item_count > 1 \
				and not _is_locked(SKEnums.PartType.WRAP):
			wrap_picker.select(randi_range(1, wrap_picker.item_count - 1))
	elif wrap_picker.selected != 0:
		wrap_picker.select(0)


func _build_body_tab() -> Control:
	var tab := VBoxContainer.new()
	tab.name = "Body"
	tab.add_child(_labeled("Body Type (Masculine ↔ Feminine):"))
	_body_type_slider = _slider(-100, 100, 0)
	tab.add_child(_slider_row(_body_type_slider))
	tab.add_child(_labeled("Body Size (Skinny ↔ Heavy):"))
	_body_size_slider = _slider(-100, 100, 0)
	tab.add_child(_slider_row(_body_size_slider))
	tab.add_child(_labeled("Musculature:"))
	_muscle_slider = _slider(-100, 100, 0)
	tab.add_child(_slider_row(_muscle_slider))
	for slider in [_body_type_slider, _body_size_slider, _muscle_slider]:
		slider.value_changed.connect(_on_slider_changed)
	return tab


## Pairs a slider with a numeric input showing its current value (like Unity's sliders).
func _slider_row(slider: HSlider) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var spin := SpinBox.new()
	spin.min_value = slider.min_value
	spin.max_value = slider.max_value
	spin.step = 1
	spin.value = slider.value
	spin.custom_minimum_size = Vector2(64, 0)
	slider.value_changed.connect(func(value: float) -> void: spin.set_value_no_signal(value))
	spin.value_changed.connect(func(value: float) -> void:
		slider.set_value_no_signal(value)
		_on_slider_changed(value)
	)
	row.add_child(spin)
	return row


func _build_colors_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Colors"
	var tab := VBoxContainer.new()
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(tab)

	# Part filter dropdown (as in the official tool): scopes the property rows to a
	# color group, a body group, or a single part's used palette cells.
	var scope_row := HBoxContainer.new()
	scope_row.add_child(_labeled("Filter - Parts"))
	_color_scope_options = OptionButton.new()
	_color_scope_options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for scope: int in SKEnums.COLOR_SCOPE_NAMES:
		_color_scope_options.add_item(SKEnums.COLOR_SCOPE_NAMES[scope], scope)
	for type: int in SKEnums.PART_TYPE_NAMES:
		_color_scope_options.add_item(SKEnums.spaced_name(SKEnums.part_type_name(type)), type + SKEnums.PART_SCOPE_OFFSET)
	_color_scope_options.select(0)
	_color_scope_options.item_selected.connect(func(index: int) -> void:
		_color_scope = _color_scope_options.get_item_id(index)
		_populate_color_panel()
	)
	scope_row.add_child(_color_scope_options)
	tab.add_child(scope_row)

	_color_panel = VBoxContainer.new()
	_color_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_child(_color_panel)
	return scroll


## Rebuilds the per-property color rows: one swatch per color property, grouped by
## color group, filtered to the palette cells the current parts actually use (unless
## "Show all color properties" is on). Swatch colors show the effective palette -
## base maps + presets + loaded recipe + custom edits.
func _populate_color_panel() -> void:
	_color_panel_dirty = false
	for child in _color_panel.get_children():
		child.queue_free()
	if not _database.is_open():
		return

	# Effective palette to sample the swatch colors from.
	var engine := SKColorEngine.new()
	var have_engine := engine.setup()
	if have_engine:
		var recipe := _current_recipe()
		_apply_recipe_colors(engine, recipe)

	var show_all: bool = ProjectSettings.get_setting("kickdot/options/show_all_color_properties", false)

	# Scope: which color groups are eligible and which used-cell set filters them.
	var scope_groups: Array = SKEnums.COLOR_GROUP_NAMES.keys()
	var cells_by_part := _used_cells_by_part()
	var used_cells := {}
	if _color_scope == SKEnums.ColorScope.ALL_PARTS:
		for part_type: int in cells_by_part:
			used_cells.merge(cells_by_part[part_type])
	elif _color_scope >= SKEnums.ColorScope.SPECIES and _color_scope <= SKEnums.ColorScope.ELEMENTS:
		# Scope ids 1..5 line up with ColorGroup values 1..5.
		scope_groups = [_color_scope]
		for part_type: int in cells_by_part:
			used_cells.merge(cells_by_part[part_type])
	elif _color_scope >= SKEnums.ColorScope.CHARACTER_HEAD and _color_scope <= SKEnums.ColorScope.CHARACTER_LOWER_BODY:
		var part_group: int = _color_scope - SKEnums.ColorScope.CHARACTER_HEAD + SKEnums.PartGroup.HEAD
		for part_type: int in SKEnums.PART_GROUP_TYPES.get(part_group, []):
			used_cells.merge(cells_by_part.get(part_type, {}))
		used_cells.merge(cells_by_part.get(0, {}))
	else:
		used_cells = (cells_by_part.get(_color_scope - SKEnums.PART_SCOPE_OFFSET, {}) as Dictionary).duplicate()
		used_cells.merge(cells_by_part.get(0, {}))
	# Key 0 above: a combined mesh's cells all land there (_used_cells_by_part can't
	# tell its parts apart), so scoped filters include them rather than showing nothing.

	var groups := {}
	for prop in _database.get_color_properties():
		var group := int(prop.color_group)
		if not groups.has(group):
			groups[group] = []
		(groups[group] as Array).append(prop)

	for group: int in SKEnums.COLOR_GROUP_NAMES:
		if not groups.has(group) or not scope_groups.has(group):
			continue
		var rows: Array = []
		for prop: Dictionary in groups[group]:
			if not show_all and not used_cells.has(Vector2i(int(prop.u), int(prop.v))):
				continue
			rows.append(prop)
		if rows.is_empty():
			continue
		var fold := _foldout_into(_color_panel, SKEnums.COLOR_GROUP_NAMES[group])
		for prop: Dictionary in rows:
			var property_id := int(prop.id)
			var row := HBoxContainer.new()
			var swatch := ColorPickerButton.new()
			swatch.custom_minimum_size = Vector2(44, 0)
			swatch.edit_alpha = false
			if have_engine:
				swatch.color = engine.get_cell_color(SKEnums.ColorType.MAIN_COLOR, int(prop.u), int(prop.v))
			swatch.color_changed.connect(_on_property_color_changed.bind(property_id, int(prop.color_group)))
			row.add_child(swatch)
			var label := Label.new()
			label.text = str(prop.name)
			row.add_child(label)
			fold.add_child(row)

	if _color_panel.get_child_count() == 0:
		var hint := Label.new()
		hint.text = "No colors to show - select a character in the scene, or enable " + \
			"\"Show all color properties\" in Options."
		_color_panel.add_child(_autowrap(hint))


## Palette cells referenced by the bound character's meshes, keyed per part type
## (sk_color_property coordinates: bottom-left origin, hence the V flip from Godot's
## top-left UVs). With a combined mesh the parts can't be told apart, so everything
## lands under one ALL_PARTS-style entry keyed 0.
func _used_cells_by_part() -> Dictionary:
	var by_part := {}
	if not _bound_valid():
		return by_part
	for child in _bound.get_children():
		if not child is Skeleton3D:
			continue
		for mesh_instance in child.get_children():
			if not (mesh_instance is MeshInstance3D and mesh_instance.mesh != null):
				continue
			var part_type := SKEnums.extract_part_type(String(mesh_instance.name))
			if not by_part.has(part_type):
				by_part[part_type] = {}
			var cells: Dictionary = by_part[part_type]
			var mesh: Mesh = mesh_instance.mesh
			for surface in mesh.get_surface_count():
				var uvs = mesh.surface_get_arrays(surface)[Mesh.ARRAY_TEX_UV]
				if not uvs is PackedVector2Array:
					continue
				for uv: Vector2 in uvs:
					var cell_u := clampi(int(floor(uv.x * 16.0)), 0, 15)
					var cell_v := 15 - clampi(int(floor(uv.y * 16.0)), 0, 15)
					cells[Vector2i(cell_u, cell_v)] = true
	return by_part


func _on_property_color_changed(color: Color, property_id: int, color_group: int) -> void:
	_custom_colors[property_id] = color
	# Editing a color detaches its group from the preset (Unity's switch to "Custom"):
	# otherwise the still-selected preset re-overwrites the edit on the next apply.
	# The group's other colors are safe - every apply folds the full effective palette
	# (preset rows included) into the base recipe.
	var picker: OptionButton = _color_pickers.get(color_group)
	if picker != null and picker.selected > 0:
		picker.select(0)
	_schedule_apply(false)
	# Don't rebuild the panel for a swatch edit: the swatch already shows the new
	# color, and a rebuild would destroy the picker popup while the user drags in it.
	_color_panel_dirty = false


func _build_options_tab() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = "Options"
	var tab := VBoxContainer.new()
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_theme_constant_override("separation", 6)
	scroll.add_child(tab)

	# --- Base Assets (EditorResourcePicker exists only inside the editor; fall back to
	# an inert placeholder when the dock is instantiated in a game/test context)
	tab.add_child(_bold_label("Base Assets"))
	var base_assets := _indented_box(tab)
	if Engine.is_editor_hint():
		_model_picker = EditorResourcePicker.new()
		_style_resource_picker(_model_picker)
		_model_picker.base_type = "PackedScene"
		_model_picker.resource_changed.connect(func(resource: Resource) -> void:
			var path := resource.resource_path if resource != null else SKCharacterBuilder.DEFAULT_BASE_MODEL
			_set_setting(SKCharacterBuilder.SETTING_BASE_MODEL, path)
		)
		base_assets.add_child(_asset_row("Model", _model_picker))

		# Builds the SkeletonProfile + BoneMap that Godot's own animation retargeting
		# needs, so they don't have to be produced by hand (steps 1-2 of
		# demos/animations/README.md). The clip's import options stay in the editor's
		# Advanced Import Settings dialog.
		var retarget_button := Button.new()
		retarget_button.text = "Create Retarget Profile + Bone Map..."
		retarget_button.tooltip_text = "Pick an animation file: writes a skeleton profile using this model's bone names, plus a bone map matched against that file's rig"
		retarget_button.pressed.connect(_on_create_retarget_resources)
		base_assets.add_child(retarget_button)

		_material_picker = EditorResourcePicker.new()
		_style_resource_picker(_material_picker)
		_material_picker.base_type = "Material"
		_material_picker.tooltip_text = "Override material; leave empty to use the generated Sidekick palette material"
		_material_picker.resource_changed.connect(func(resource: Resource) -> void:
			_set_setting("kickdot/build/material_override", resource.resource_path if resource != null else "")
		)
		base_assets.add_child(_asset_row("Material", _material_picker))

		_anim_picker = EditorResourcePicker.new()
		_style_resource_picker(_anim_picker)
		_anim_picker.base_type = "AnimationLibrary"
		_anim_picker.tooltip_text = "Optional: built characters get an AnimationPlayer with this library"
		_anim_picker.resource_changed.connect(func(resource: Resource) -> void:
			_set_setting("kickdot/build/animation_library", resource.resource_path if resource != null else "")
		)
		base_assets.add_child(_asset_row("Animation Library", _anim_picker))
	else:
		for label_text in ["Model", "Material", "Animation Library"]:
			var placeholder := LineEdit.new()
			placeholder.editable = false
			placeholder.placeholder_text = "(editor only)"
			base_assets.add_child(_asset_row(label_text, placeholder))

	# --- Asset Library
	tab.add_child(_bold_label("Asset Library"))
	var asset_library := _indented_box(tab)
	_asset_root_edit = LineEdit.new()
	_asset_root_edit.tooltip_text = "Project folder holding the imported Synty assets; the part library scans it recursively"
	_asset_root_edit.text = ProjectSettings.get_setting(
		SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	_asset_root_edit.text_submitted.connect(func(_text: String) -> void: _apply_asset_root())
	_asset_root_edit.focus_exited.connect(_apply_asset_root)
	asset_library.add_child(_asset_row("Asset Root", _asset_root_edit))

	var download_row := HBoxContainer.new()
	download_row.add_theme_constant_override("separation", 8)
	var download_button := Button.new()
	download_button.text = "Update Base + Database"
	download_button.tooltip_text = "Fetch the latest Sidekick tool and database from Synty's public GitHub releases and import them"
	download_button.disabled = not Engine.is_editor_hint()
	download_button.pressed.connect(_on_download_packages_pressed)
	download_row.add_child(download_button)
	_release_label = Label.new()
	_release_label.tooltip_text = "Release tag of the last downloaded Sidekick packages"
	download_row.add_child(_release_label)
	asset_library.add_child(download_row)

	var import_button := Button.new()
	import_button.text = "Import Unity Packages..."
	import_button.tooltip_text = "Extract Sidekick .unitypackage files (Synty Store downloads) into the asset root"
	import_button.disabled = not Engine.is_editor_hint()
	import_button.pressed.connect(_on_import_packages_pressed)
	asset_library.add_child(import_button)

	var library_row := HBoxContainer.new()
	library_row.add_theme_constant_override("separation", 8)
	var update_button := Button.new()
	update_button.text = "Update Part Library"
	update_button.pressed.connect(refresh)
	library_row.add_child(update_button)
	_parts_count_label = Label.new()
	library_row.add_child(_parts_count_label)
	asset_library.add_child(library_row)

	# Generated meshes are cached under content-hashed names, so editing a character
	# leaves its previous mesh behind. This drops the ones no scene uses any more.
	var sweep_button := Button.new()
	sweep_button.text = "Clear Unused Cache"
	sweep_button.tooltip_text = "Delete cached character meshes that no scene references. Save your scenes first so in-progress work is seen as in use."
	sweep_button.pressed.connect(_on_sweep_cache)
	asset_library.add_child(sweep_button)

	# --- Prefab Options (build behaviors not yet implemented are shown disabled)
	tab.add_child(_bold_label("Prefab Options"))
	var prefab_options := _indented_box(tab)
	var combine := _check_row("Combine Character Meshes",
		ProjectSettings.get_setting("kickdot/build/combine_meshes", false), true,
		"Merge all parts into a single mesh with one unified skin and merged blend shapes")
	(combine.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting("kickdot/build/combine_meshes", on)
		_schedule_apply(true)
	)
	prefab_options.add_child(combine)
	var body_shapes := _check_row("Combine Body Blend Shapes",
		ProjectSettings.get_setting("kickdot/build/combine_body_blend_shapes", true), true,
		"Keep body blend shapes (body type/size/muscle sliders) on the combined mesh")
	(body_shapes.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting("kickdot/build/combine_body_blend_shapes", on)
		_schedule_apply(true)
	)
	prefab_options.add_child(body_shapes)
	var facial_shapes := _check_row("Combine Facial Blend Shapes",
		ProjectSettings.get_setting("kickdot/build/combine_facial_blend_shapes", true), true,
		"Keep facial blend shapes on the combined mesh (uncheck to shrink the mesh when facial animation isn't needed)")
	(facial_shapes.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting("kickdot/build/combine_facial_blend_shapes", on)
		_schedule_apply(true)
	)
	prefab_options.add_child(facial_shapes)
	var dynamic_bones := _check_row("Simulate dynamic bones",
		ProjectSettings.get_setting(SKCharacterBuilder.SETTING_SIMULATE_DYNAMIC_BONES, false), true,
		"Spring physics for the loose chains Synty rigs into capes, helmet plumes, hip straps and tails, so they swing with the character instead of moving rigidly")
	(dynamic_bones.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting(SKCharacterBuilder.SETTING_SIMULATE_DYNAMIC_BONES, on)
		_schedule_apply(true)
	)
	tab.add_child(dynamic_bones)

	var own_meshes := _check_row("Show generated meshes in scene tree",
		ProjectSettings.get_setting("kickdot/build/own_generated_meshes", true), true,
		"Generated meshes appear in the Scene dock and are saved with the scene; their mesh data is stored once in the binary resource cache (addons/kickdot/cache/), so scene files stay small")
	(own_meshes.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting("kickdot/build/own_generated_meshes", on)
		_schedule_apply(true)
	)
	prefab_options.add_child(own_meshes)

	# --- Tool Options
	tab.add_child(_bold_label("Tool Options"))
	var tool_options := _indented_box(tab)
	var show_colors := _check_row("Show all color properties",
		ProjectSettings.get_setting("kickdot/options/show_all_color_properties", false), true,
		"Show every color property instead of only those used by the current parts (used by the Colors tab)")
	(show_colors.get_child(0) as CheckBox).toggled.connect(func(on: bool) -> void:
		_set_setting("kickdot/options/show_all_color_properties", on)
		_color_panel_dirty = true
	)
	tool_options.add_child(show_colors)

	var missing := _check_row("Show missing parts warning",
		ProjectSettings.get_setting("kickdot/options/show_missing_parts_warning", true), true,
		"Warn when a loaded character references parts that are not in the project")
	(missing.get_child(0) as CheckBox).toggled.connect(
		func(on: bool) -> void: _set_setting("kickdot/options/show_missing_parts_warning", on))
	tool_options.add_child(missing)

	# --- Links
	var links_margin := MarginContainer.new()
	for margin in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		links_margin.add_theme_constant_override(margin, 6)
	var links := HBoxContainer.new()
	links.add_theme_constant_override("separation", 8)
	var docs := Button.new()
	docs.text = "Documentation"
	docs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	docs.pressed.connect(func() -> void:
		var pdf := "res://synty_assets/docs/SidekickCharacters_UserGuide.pdf"
		if FileAccess.file_exists(pdf):
			OS.shell_open(ProjectSettings.globalize_path(pdf))
		else:
			OS.shell_open("https://syntystore.com")
	)
	links.add_child(docs)
	var store := Button.new()
	store.text = "Synty Store"
	store.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	store.pressed.connect(func() -> void: OS.shell_open("https://syntystore.com"))
	links.add_child(store)
	var tutorials := Button.new()
	tutorials.text = "Tutorials"
	tutorials.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tutorials.pressed.connect(func() -> void: OS.shell_open("https://www.youtube.com/@syntystudios"))
	links.add_child(tutorials)
	links_margin.add_child(links)
	tab.add_child(links_margin)

	return scroll


## EditorResourcePicker's internal assign button is flat (no background stylebox in
## its normal state) - invisible in the Inspector, but in a plain dock it doesn't read
## as an input field. Give it the LineEdit background so it matches the Asset Root row.
func _style_resource_picker(picker: Control) -> void:
	picker.ready.connect(func() -> void:
		var badge_hidden := false
		for child in picker.get_children():
			var button := child as Button
			if button == null:
				continue
			if not badge_hidden:
				# The first Button child is the linked-resources ("external to scene")
				# badge, and clicking it triggers Make Unique - meaningless for these
				# path-backed pickers. The engine re-shows it on every resource change,
				# so keep re-hiding it.
				badge_hidden = true
				button.hide()
				button.visibility_changed.connect(button.hide)
			elif button.size_flags_horizontal & Control.SIZE_EXPAND_FILL == Control.SIZE_EXPAND_FILL:
				# The assign button is the only child with expand-fill (its remaining
				# siblings are the quick-load and edit-menu buttons).
				button.flat = false
				button.add_theme_stylebox_override("normal", picker.get_theme_stylebox("normal", "LineEdit"))
				break
	, CONNECT_ONE_SHOT)

	# These pickers persist only resource *paths* in the project settings, so "Make
	# Unique" (an embedded, pathless copy) would silently reset the setting. Strip both
	# entries from the lazily-created edit menu (ids 4/5 in Godot 4.7's
	# EditorResourcePicker::MenuOption enum; the menu rebuilds on every popup).
	picker.child_entered_tree.connect(func(child: Node) -> void:
		var menu := child as PopupMenu
		if menu == null:
			return
		menu.about_to_popup.connect(func() -> void:
			for id in [4, 5]:
				var index := menu.get_item_index(id)
				if index >= 0:
					menu.remove_item(index)
		)
	)


func _asset_row(label_text: String, picker: Control) -> Control:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	# Wide enough for the longest label ("Animation Library") so all inputs align.
	label.custom_minimum_size = Vector2(140, 0)
	row.add_child(label)
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picker)
	return row


func _check_row(label_text: String, checked: bool, enabled: bool, tooltip: String) -> Control:
	var row := HBoxContainer.new()
	var check := CheckBox.new()
	check.text = label_text
	check.button_pressed = checked
	check.disabled = not enabled
	check.tooltip_text = tooltip
	row.add_child(check)
	return row


func _bold_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", get_theme_font("bold", "EditorFonts"))
	return label


func _set_setting(setting_name: String, value: Variant) -> void:
	ProjectSettings.set_setting(setting_name, value)
	ProjectSettings.save()


const ROW_BUTTON_WIDTH := 28.0

## A preset row: [🔒] [✕] [◀] [▶] [🎲] [dropdown], like the Unity tool. Labels get a
## fixed width and rows without ✕ get a spacer, so buttons and inputs align in
## columns. lock_type >= 0 adds a lock toggle that keeps the slot out of randomize
## and preset application.
func _preset_row(label_text: String, picker: OptionButton, with_clear: bool, label_width := 120, lock_type := -1) -> Control:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(label_width, 0)
	label.clip_text = true
	row.add_child(label)

	if lock_type >= 0:
		var lock := Button.new()
		lock.toggle_mode = true
		lock.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
		lock.tooltip_text = "Lock this part: randomize and presets won't change it"
		_set_lock_icon(lock, false)
		lock.toggled.connect(func(locked: bool) -> void:
			_part_locks[lock_type] = locked
			_set_lock_icon(lock, locked)
			_update_lock_warning()
		)
		row.add_child(lock)

	if with_clear:
		var clear := Button.new()
		clear.text = "✕"
		clear.tooltip_text = "Clear"
		clear.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
		clear.pressed.connect(func() -> void:
			picker.select(0)
			picker.item_selected.emit(0)
		)
		row.add_child(clear)
	else:
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
		row.add_child(spacer)

	var prev := Button.new()
	prev.text = "◀"
	prev.tooltip_text = "Previous"
	prev.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
	prev.pressed.connect(_step_picker.bind(picker, -1))
	row.add_child(prev)

	var next := Button.new()
	next.text = "▶"
	next.tooltip_text = "Next"
	next.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
	next.pressed.connect(_step_picker.bind(picker, 1))
	row.add_child(next)

	var random := Button.new()
	if ResourceLoader.exists(RANDOM_IMAGE):
		random.icon = load(RANDOM_IMAGE)
	else:
		random.text = "🎲"
	random.tooltip_text = "Random"
	random.custom_minimum_size = Vector2(ROW_BUTTON_WIDTH, 0)
	random.pressed.connect(_randomize_picker.bind(picker))
	row.add_child(random)

	picker.fit_to_longest_item = false
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.clip_text = true
	row.add_child(picker)
	return row


func _set_lock_icon(lock: Button, locked: bool) -> void:
	if Engine.is_editor_hint() and has_theme_icon("Lock", "EditorIcons"):
		lock.icon = get_theme_icon("Lock" if locked else "Unlock", "EditorIcons")
		lock.text = ""
	else:
		lock.text = "🔒" if locked else "🔓"


func _is_locked(part_type: int) -> bool:
	return _part_locks.get(part_type, false)


func _locked_count() -> int:
	var count := 0
	for part_type: int in _part_locks:
		if _part_locks[part_type]:
			count += 1
	return count


func _update_lock_warning() -> void:
	if _lock_warning == null:
		return
	var count := _locked_count()
	_lock_warning.visible = count > 0
	_lock_warning.text = "⚠ %d locked part%s will be kept by randomize and presets." % [
		count, "" if count == 1 else "s"]


## A filter "pill": a rounded rectangle with the label on the left and a checkbox on
## the right (Unity's filter style). Clicking anywhere on the pill toggles it.
func _make_filter_pill(text: String, on_toggled: Callable) -> Dictionary:
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.07)
	style.set_corner_radius_all(3)
	style.content_margin_left = 8
	style.content_margin_right = 4
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	panel.add_theme_stylebox_override("panel", style)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = text
	row.add_child(label)
	var check := CheckBox.new()
	check.button_pressed = true
	check.toggled.connect(on_toggled)
	row.add_child(check)
	panel.add_child(row)
	panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			check.button_pressed = not check.button_pressed
	)
	return { "panel": panel, "check": check }


## A vertically stacked, left-indented content box under a section header.
func _indented_box(parent: Control, indent := 14) -> VBoxContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", indent)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(box)
	parent.add_child(margin)
	return box


## Cycles through a picker's presets (skipping the "- none -" entry), wrapping around.
func _step_picker(picker: OptionButton, direction: int) -> void:
	if picker.item_count <= 1:
		return
	var count := picker.item_count - 1
	var current := picker.selected - 1   # -1 when "none" is selected
	var next_index := posmod(current + direction, count) if current >= 0 else (0 if direction > 0 else count - 1)
	picker.select(next_index + 1)
	picker.item_selected.emit(next_index + 1)


func _randomize_picker(picker: OptionButton) -> void:
	if picker.item_count <= 1:
		return
	var choice := randi_range(1, picker.item_count - 1)
	picker.select(choice)
	picker.item_selected.emit(choice)


## Squares off the editor theme's rounded tab corners to match the Unity tool's look.
func _square_tab_corners(tabs: TabContainer) -> void:
	for style_name in ["tab_selected", "tab_unselected", "tab_hovered", "tab_disabled", "tab_focus", "panel"]:
		var style := tabs.get_theme_stylebox(style_name, "TabContainer")
		if style is StyleBoxFlat:
			var flat := (style as StyleBoxFlat).duplicate() as StyleBoxFlat
			flat.set_corner_radius_all(0)
			tabs.add_theme_stylebox_override(style_name, flat)


## Creates a collapsible section, adds it to `parent`, and returns the content box
## that section rows should be added to.
func _foldout_into(parent: Control, title: String) -> VBoxContainer:
	var fold := FoldableContainer.new()
	fold.title = title
	var inner := VBoxContainer.new()
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fold.add_child(inner)
	parent.add_child(fold)
	return inner


func _labeled(text: String) -> Label:
	var label := Label.new()
	label.text = text
	return label


func _slider(minimum: float, maximum: float, value: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = minimum
	slider.max_value = maximum
	slider.value = value
	return slider


# ---------------------------------------------------------------- data loading

func refresh() -> void:
	_library.scan()
	if _database.is_open():
		_database.close()
	# A missing database is the expected first-run state (setup panel handles it);
	# only attempt to open - and report failures - when the file actually exists.
	var db_path: String = ProjectSettings.get_setting(
		SKDatabase.SETTING_DB_PATH, SKDatabase.DEFAULT_DB_PATH)
	var db_ok := FileAccess.file_exists(db_path) and _database.open()

	_species_options.clear()
	_species_options_parts.clear()
	if db_ok:
		for species in _database.get_available_species(_library):
			var icon := _blob_icon("species_%d" % int(species.id), _database.get_species_image(int(species.id)))
			for options: OptionButton in [_species_options, _species_options_parts]:
				options.add_item(str(species.name), int(species.id))
				if icon != null:
					options.set_item_icon(options.item_count - 1, icon)
		# Socket-bone movement data, baked so rebuilds (incl. runtime) need no database.
		SKRigMovement.bake(_database)
		# Face poses/cycles from the imported Unity .anim clips -> JSON + AnimationLibrary.
		SKFacePoses.bake()
	_populate_filters()
	_populate_outfit_filters()
	_populate_preset_pickers()
	_populate_body_shape_picker()
	_populate_part_pickers()
	_populate_color_pickers()

	var db_text := "DB v%s" % _database.get_version() if db_ok else "DB missing"
	_status.text = "%d parts found · %s" % [_library.part_count(), db_text]
	if _parts_count_label != null:
		_parts_count_label.text = "%d parts in library" % _library.part_count()

	# First run (or wrong asset root): swap the tabs for the setup panel until both
	# setup steps are done - step 1 (tool + database download) and step 2 (content
	# packs, which provide the parts).
	var setup_done := db_ok and _library.part_count() > 0
	if _setup_panel != null:
		_setup_panel.visible = not setup_done
		_tabs.visible = setup_done
		_bottom.visible = setup_done
	var sqlite_ok := SKSqliteInstaller.is_installed()
	var base_model_path: String = ProjectSettings.get_setting(
		SKCharacterBuilder.SETTING_BASE_MODEL, SKCharacterBuilder.DEFAULT_BASE_MODEL)
	var base_ok := db_ok and FileAccess.file_exists(base_model_path)
	if _sqlite_button != null:
		# Done: swap the button for the green confirmation.
		_sqlite_button.visible = not sqlite_ok
		_sqlite_button.disabled = not Engine.is_editor_hint()
		_sqlite_ok_label.visible = sqlite_ok
	if _setup_download_button != null:
		# Done: the green confirmation replaces the button - during setup there is
		# nothing to update; the Options tab owns the update button permanently.
		_download_ok_label.visible = base_ok
		_setup_download_button.visible = not base_ok
		_setup_download_button.disabled = not Engine.is_editor_hint() or not sqlite_ok
	if _setup_import_button != null:
		_setup_import_button.disabled = not Engine.is_editor_hint() \
			or not (db_ok or FileAccess.file_exists(base_model_path))
	if _asset_root_edit != null and not _asset_root_edit.has_focus():
		_asset_root_edit.text = ProjectSettings.get_setting(
			SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	if _release_label != null:
		var release := SKPackageDownloader.installed_version()
		_release_label.text = release if not release.is_empty() else "(not downloaded)"
	_sync_asset_pickers()
	_color_panel_dirty = true
	if _tabs != null and _tabs.get_current_tab_control() != null \
			and _tabs.get_current_tab_control().name == "Colors":
		_populate_color_panel()


## Reflects the current project settings in the Base Assets pickers.
func _sync_asset_pickers() -> void:
	if _model_picker == null:
		return
	var model_path: String = ProjectSettings.get_setting(
		SKCharacterBuilder.SETTING_BASE_MODEL, SKCharacterBuilder.DEFAULT_BASE_MODEL)
	_model_picker.edited_resource = load(model_path) if ResourceLoader.exists(model_path) else null
	var material_path: String = ProjectSettings.get_setting("kickdot/build/material_override", "")
	_material_picker.edited_resource = load(material_path) if ResourceLoader.exists(material_path) else null
	var animation_path: String = ProjectSettings.get_setting("kickdot/build/animation_library", "")
	_anim_picker.edited_resource = load(animation_path) if ResourceLoader.exists(animation_path) else null


func _selected_species_id() -> int:
	if _species_options.selected < 0:
		return 1
	return _species_options.get_item_id(_species_options.selected)


func _is_unrestricted_selected() -> bool:
	if _species_options.selected < 0:
		return false
	return _species_options.get_item_text(_species_options.selected) == "Unrestricted"


## Filter checkboxes: only filters that have at least one available preset (with the
## starter pack that's "Fantasy - Knights" and "Sci-fi - Civilians", like Unity).
func _populate_filters() -> void:
	for child in _filter_list.get_children():
		child.queue_free()
	_filter_checks.clear()
	if not _database.is_open():
		return
	for filter in _database.get_preset_filters():
		var presets := _database.filter_available_presets(
			_database.get_presets_for_filter(int(filter.id)), _library)
		if presets.is_empty():
			continue
		var term := str(filter.filter_term).strip_edges()
		var pill := _make_filter_pill(term, func(_on: bool) -> void: _populate_preset_pickers())
		(pill.check as CheckBox).set_meta("filter_id", int(filter.id))
		_filter_list.add_child(pill.panel)
		_filter_checks[term] = pill.check


func _set_all_filters(enabled: bool) -> void:
	for check: CheckBox in _filter_checks.values():
		check.set_pressed_no_signal(enabled)
	_populate_preset_pickers()


## Preset dropdown contents = presets from the checked filters + base-only presets,
## availability-filtered; Head presets additionally species-filtered - exact Unity
## behavior ("only filter head part presets by species"): a robot preset is offered
## to a Human, and applying it equips the robot parts even though the species-filtered
## part dropdowns wouldn't list them individually (see _select_part_in_picker).
func _populate_preset_pickers() -> void:
	var pool: Array[Dictionary] = []
	if _database.is_open():
		var seen := {}
		for check: CheckBox in _filter_checks.values():
			if not check.button_pressed:
				continue
			var filter_id: int = check.get_meta("filter_id")
			for preset in _database.filter_available_presets(
					_database.get_presets_for_filter(filter_id), _library):
				if not seen.has(int(preset.id)):
					seen[int(preset.id)] = true
					pool.append(preset)
		for preset in _database.get_base_only_presets(_library):
			if not seen.has(int(preset.id)):
				seen[int(preset.id)] = true
				pool.append(preset)

	var species_id := _selected_species_id()
	var unrestricted := _is_unrestricted_selected()
	for group: int in _preset_pickers:
		var picker: OptionButton = _preset_pickers[group]
		var previous := picker.get_item_text(picker.selected) if picker.selected > 0 else ""
		picker.clear()
		picker.add_item("- none -", 0)
		var names: Array[String] = []
		var by_name := {}
		for preset in pool:
			if int(preset.part_group) != group:
				continue
			if group == SKEnums.PartGroup.HEAD and not unrestricted and int(preset.ptr_species) != species_id:
				continue
			names.append(str(preset.name))
			by_name[str(preset.name)] = int(preset.id)
		names.sort()
		for preset_name in names:
			var preset_id: int = by_name[preset_name]
			picker.add_item(preset_name, preset_id)
			var icon := _blob_icon("part_preset_%d_%d" % [preset_id, group],
				_database.get_part_preset_image(preset_id, group) if _database.is_open() else PackedByteArray())
			if icon != null:
				picker.set_item_icon(picker.item_count - 1, icon)
			if preset_name == previous:
				picker.select(picker.item_count - 1)


func _populate_body_shape_picker() -> void:
	_body_shape_picker.clear()
	_body_shape_picker.add_item("- none -", 0)
	if not _database.is_open():
		return
	for preset in _database.get_body_shape_presets():
		_body_shape_picker.add_item(str(preset.name), int(preset.id))
		var icon := _blob_icon("body_preset_%d" % int(preset.id), _database.get_body_shape_preset_image(int(preset.id)))
		if icon != null:
			_body_shape_picker.set_item_icon(_body_shape_picker.item_count - 1, icon)


func _populate_part_pickers() -> void:
	_update_species_part_filter()
	for type: int in _part_pickers:
		var picker: OptionButton = _part_pickers[type]
		var previous := picker.get_item_text(picker.selected) if picker.selected > 0 else ""
		picker.clear()
		picker.add_item("- none -")
		for part_name: String in _library.get_parts_of_type(type):
			if not _outfit_enabled(part_name) or not _species_allows(part_name):
				continue
			picker.add_item(part_name)
			if part_name == previous:
				picker.select(picker.item_count - 1)
		if picker.selected == 0 and not previous.is_empty():
			if previous.contains("_BASE_"):
				# Species switch (Unity behavior): a base part of the previous species
				# swaps to the new species' base part.
				for i in range(1, picker.item_count):
					if picker.get_item_text(i).contains("_BASE_"):
						picker.select(i)
						break
			elif not _switching_species and _outfit_enabled(previous) \
					and not _species_allows(previous) and _library.has_part(previous):
				# A preset-equipped part outside the species filter (Unity keeps such
				# parts on the character); only a species switch drops it to "none".
				picker.add_item(previous)
				picker.select(picker.item_count - 1)


## Parts allowed for the selected species (sk_part_species_link, Unity parity).
## Empty when the database is unavailable, which disables filtering.
func _update_species_part_filter() -> void:
	_species_part_names = _database.get_species_part_names(_selected_species_id()) \
		if _database.is_open() else {}


func _species_allows(part_name: String) -> bool:
	return _species_part_names.is_empty() or _species_part_names.has(part_name)


func _populate_color_pickers() -> void:
	for group: int in _color_pickers:
		var picker: OptionButton = _color_pickers[group]
		picker.clear()
		picker.add_item("- none -", 0)
		if not _database.is_open():
			continue
		var species_filter := -1
		if group == SKEnums.ColorGroup.SPECIES and not _is_unrestricted_selected():
			species_filter = _selected_species_id()
		for preset in _database.get_color_presets(species_filter, group):
			picker.add_item(str(preset.name), int(preset.id))
			var icon := _blob_icon("color_preset_%d_%d" % [int(preset.id), group],
				_database.get_color_preset_image(int(preset.id), group))
			if icon != null:
				picker.set_item_icon(picker.item_count - 1, icon)
		# Unity defaults each color group to its first preset, never to "none" - the shipped
		# base palette contains placeholder colors (e.g. a red sclera) that presets overwrite.
		if picker.item_count > 1:
			picker.select(1)


# ---------------------------------------------------------------- interactions

func _on_species_selected(index: int) -> void:
	if _species_options_parts.selected != index:
		_species_options_parts.select(index)
	# A species change is a fresh start - don't carry another recipe's unavailable
	# parts into the new character invisibly.
	_missing_parts.clear()
	_populate_preset_pickers()
	_switching_species = true
	_populate_part_pickers()
	_switching_species = false
	_populate_color_pickers()
	_schedule_apply(true)


func _on_preset_picked(index: int, group: int) -> void:
	var picker: OptionButton = _preset_pickers[group]
	if index <= 0 or not _database.is_open():
		if index == 0:
			for type: int in SKEnums.PART_GROUP_TYPES.get(group, []):
				(_part_pickers[type] as OptionButton).select(0)
			_schedule_apply(true)
		return
	_apply_part_preset(picker.get_item_id(index), group)
	_schedule_apply(true)


func _on_body_shape_picked(index: int) -> void:
	if index <= 0 or not _database.is_open():
		return
	var preset_id := _body_shape_picker.get_item_id(index)
	for preset in _database.get_body_shape_presets():
		if int(preset.id) == preset_id:
			# DB values and the sliders share Unity's -100..100 convention.
			_body_type_slider.value = float(preset.body_type)
			_body_size_slider.value = float(preset.body_size)
			_muscle_slider.value = float(preset.musculature)
			return


## Applies a part preset: clears every slot in the preset's part group, then selects
## the preset's parts in the Parts tab pickers. Locked slots are left untouched
## (unlike Unity, whose preset randomize ignores locks - a known bug there).
func _apply_part_preset(preset_id: int, group: int) -> void:
	for type: int in SKEnums.PART_GROUP_TYPES.get(group, []):
		if not _is_locked(type):
			(_part_pickers[type] as OptionButton).select(0)
	for row in _database.get_part_preset_rows(preset_id):
		var part_name := str(row.get("part_name", ""))
		if part_name.is_empty() or part_name == "None":
			continue
		if _is_locked(SKEnums.extract_part_type(part_name)):
			continue
		_select_part_in_picker(part_name)


func _on_randomize() -> void:
	# The official tool's "Randomize Character" behavior: randomizes every preset row on
	# the tab - parts per group, the body shape preset (whose body_type is always ±100,
	# masculine or feminine - no middle), and the color presets (Elements excluded).
	for group: int in _preset_pickers:
		_randomize_picker(_preset_pickers[group])
	_randomize_picker(_body_shape_picker)
	for group: int in _PRESET_COLOR_GROUPS:
		_randomize_picker(_color_pickers[group])
	if not _bound_valid():
		_status.text = "Randomized. Press New Character to create one."


func _select_part_in_picker(part_name: String) -> void:
	var type := SKEnums.extract_part_type(part_name)
	if not _part_pickers.has(type):
		return
	var picker: OptionButton = _part_pickers[type]
	for i in picker.item_count:
		if picker.get_item_text(i) == part_name:
			picker.select(i)
			return
	# Unity parity: presets equip their parts directly on the character even when the
	# species filter keeps them out of the individual part dropdowns (e.g. a robot
	# preset on a Human) - list the equipped part so the recipe includes it.
	if _library.has_part(part_name):
		picker.add_item(part_name)
		picker.select(picker.item_count - 1)


func _on_load_recipe() -> void:
	var dialog := EditorFileDialog.new()
	dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	dialog.add_filter("*.sk", "Sidekick Character")
	dialog.file_selected.connect(_load_recipe_file)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


func _on_save_recipe() -> void:
	var dialog := EditorFileDialog.new()
	dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
	dialog.add_filter("*.sk", "Sidekick Character")
	dialog.file_selected.connect(func(path: String) -> void:
		# Same source policy as export: the bound character's recipe when one is bound
		# (WYSIWYG), the dock UI state otherwise. Snapshot the palette so the file
		# carries the full Unity-compatible color state (ColorSet + ColorRows).
		var recipe: SKRecipe
		if _bound_valid() and not _bound.get_recipe().parts.is_empty():
			recipe = _bound.get_recipe()
		else:
			recipe = _current_recipe()
		var colors := SKColorEngine.new()
		if colors.setup():
			_apply_recipe_colors(colors, recipe)
		var error := recipe.save_to_file(path, _database, colors)
		_status.text = "Saved %d parts to %s" % [recipe.parts.size(), path] if error == OK \
			else "Save failed (%s)" % error
	)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


func _on_export_glb() -> void:
	var dialog := EditorFileDialog.new()
	dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
	dialog.add_filter("*.glb", "Binary glTF Scene")
	dialog.file_selected.connect(export_glb)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


func _on_export_scene() -> void:
	var dialog := EditorFileDialog.new()
	dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
	dialog.add_filter("*.scn", "Binary Godot Scene")
	dialog.add_filter("*.tscn", "Text Godot Scene")
	dialog.file_selected.connect(export_scene)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


# ---------------------------------------------------------------- package import

func _apply_asset_root() -> void:
	var root := _asset_root_edit.text.strip_edges()
	if root.is_empty():
		root = SKPartLibrary.DEFAULT_SCAN_ROOT
	var current: String = ProjectSettings.get_setting(
		SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	if root == current:
		return
	_set_setting(SKPartLibrary.SETTING_SCAN_ROOT, root)
	refresh()


## Step 1-2 of the animation workflow: a SkeletonProfile carrying this rig's bone names
## (what the Skeleton3D menu's "Export Skeleton Profile" produces) and a BoneMap matched
## against the chosen clip's rig. Both land next to the clip, ready to be selected in its
## Advanced Import Settings.
func _on_create_retarget_resources() -> void:
	if not Engine.is_editor_hint():
		return
	var dialog := EditorFileDialog.new()
	dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	dialog.title = "Pick an animation file to build a bone map for"
	for extension in ["*.fbx", "*.glb", "*.gltf", "*.dae", "*.blend", "*.tscn", "*.scn"]:
		dialog.add_filter(extension)
	dialog.file_selected.connect(_create_retarget_resources)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


func _create_retarget_resources(animation_path: String) -> void:
	var model_path: String = ProjectSettings.get_setting(
		SKCharacterBuilder.SETTING_BASE_MODEL, SKCharacterBuilder.DEFAULT_BASE_MODEL)
	var model_scene := load(model_path) as PackedScene
	var target := SKRetargetSetup.skeleton_of(model_scene) if model_scene != null else null
	if target == null:
		_status.text = "No skeleton in the base model (%s)." % model_path
		return

	# A clip set to import as an AnimationLibrary has no scene to read a rig from.
	var source_resource := load(animation_path)
	var source: Skeleton3D = null
	if source_resource is PackedScene:
		source = SKRetargetSetup.skeleton_of(source_resource)
	if source == null:
		target.free()
		_status.text = "No skeleton in %s - set its Import As back to \"Scene\", " % animation_path.get_file() \
			+ "build the bone map, then switch it to \"Animation Library\"."
		return

	var profile := SKRetargetSetup.build_profile(target)
	var matched: Array[String] = []
	var bone_map := SKRetargetSetup.build_bone_map(profile, source, matched)
	target.free()
	source.free()

	var directory := animation_path.get_base_dir()
	var profile_path := directory.path_join("sidekick_profile.tres")
	var map_path := directory.path_join("%s_bone_map.tres" % animation_path.get_file().get_basename())
	var error := ResourceSaver.save(profile, profile_path)
	if error == OK:
		# Re-load so the map references the saved profile, not an in-memory copy.
		bone_map.profile = load(profile_path)
		error = ResourceSaver.save(bone_map, map_path)
	if error != OK:
		_status.text = "Could not write retarget resources (%s)" % error_string(error)
		return

	EditorInterface.get_resource_filesystem().scan()
	_status.text = "Created %s + %s - matched %d of %d bones. Now set the bone map (and " \
		% [profile_path.get_file(), map_path.get_file(), matched.size(), profile.bone_size] \
		+ "Fix Silhouette, threshold 0) in the clip's Advanced Import Settings."


## Frees cached meshes that no scene uses. The scene currently open is passed in as a
## live root so a character built but not yet saved is not swept out from under the user.
func _on_sweep_cache() -> void:
	var live: Array[Node] = []
	if Engine.is_editor_hint():
		var edited := EditorInterface.get_edited_scene_root()
		if edited != null:
			live.append(edited)
	var result := SKResourceCache.sweep_unused(live)
	if Engine.is_editor_hint():
		EditorInterface.get_resource_filesystem().scan()
	_status.text = "Cache: removed %d unused file%s, freed %.1f MB" % [
		int(result.removed), "" if int(result.removed) == 1 else "s",
		float(result.bytes) / 1048576.0]


func _on_import_packages_pressed() -> void:
	if not Engine.is_editor_hint() or _importer != null or _downloader != null \
			or _sqlite_installer != null:
		return
	var dialog := EditorFileDialog.new()
	dialog.access = EditorFileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILES
	dialog.add_filter("*.unitypackage", "Unity Package")
	dialog.files_selected.connect(_start_package_import)
	EditorInterface.popup_dialog_centered_ratio(dialog, 0.5)


func _on_install_sqlite_pressed() -> void:
	if not Engine.is_editor_hint() or _sqlite_installer != null or _importer != null \
			or _downloader != null:
		return
	_sqlite_installer = SKSqliteInstaller.new()
	_sqlite_installer.progress.connect(_on_import_progress)
	_sqlite_installer.finished.connect(_on_sqlite_install_finished)
	add_child(_sqlite_installer)
	_show_import_popup("Contacting github.com/2shady4u...")
	_sqlite_installer.start()


func _on_sqlite_install_finished(error: String) -> void:
	if _sqlite_installer != null:
		_sqlite_installer.queue_free()
		_sqlite_installer = null
	if _import_popup != null:
		_import_popup.hide()
	if not error.is_empty():
		_status.text = "SQLite install failed: %s" % error if error != "cancelled" \
			else "SQLite install cancelled."
		return
	_status.text = "godot-sqlite installed - restart the editor to load it."
	var restart := ConfirmationDialog.new()
	restart.dialog_text = "godot-sqlite was installed to addons/godot-sqlite.\n" + \
		"The editor must restart to load the extension. Restart now?"
	restart.ok_button_text = "Restart Editor"
	restart.confirmed.connect(func() -> void: EditorInterface.restart_editor(true))
	EditorInterface.popup_dialog_centered(restart)


func _on_download_packages_pressed() -> void:
	if not Engine.is_editor_hint() or _importer != null or _downloader != null \
			or _sqlite_installer != null:
		return
	_downloader = SKPackageDownloader.new()
	_downloader.progress.connect(_on_import_progress)
	_downloader.finished.connect(_on_download_finished)
	add_child(_downloader)
	_show_import_popup("Contacting github.com/SyntyStudios...")
	_downloader.start()


func _on_download_finished(paths: PackedStringArray, error: String) -> void:
	if _downloader != null:
		_downloader.queue_free()
		_downloader = null
	if not error.is_empty():
		if _import_popup != null:
			_import_popup.hide()
		_status.text = "Download failed: %s" % error if error != "cancelled" else "Download cancelled."
		return
	# Hand the downloaded tool + database straight to the importer; its finish
	# path does the scan/refresh/status reporting.
	_start_package_import(paths)


func _start_package_import(paths: PackedStringArray) -> void:
	if paths.is_empty() or _importer != null:
		return
	_importer = SKUnitypackageImporter.new()
	_importer.progress.connect(_on_import_progress)
	_importer.finished.connect(_on_import_finished)
	_show_import_popup("Importing %d package(s)..." % paths.size())
	var root: String = ProjectSettings.get_setting(
		SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	if not _importer.start(paths, root):
		_import_popup.hide()
		_importer = null
		_status.text = "Import could not start - see Output."


func _show_import_popup(message: String) -> void:
	if _import_popup == null:
		_import_popup = PopupPanel.new()
		_import_popup.exclusive = true
		var box := VBoxContainer.new()
		box.custom_minimum_size = Vector2(320, 0)
		box.add_theme_constant_override("separation", 8)
		_import_msg = Label.new()
		box.add_child(_autowrap(_import_msg))
		_import_bar = ProgressBar.new()
		_import_bar.max_value = 1.0
		box.add_child(_import_bar)
		var cancel := Button.new()
		cancel.text = "Cancel"
		cancel.pressed.connect(func() -> void:
			if _importer != null:
				_importer.cancel()
			if _downloader != null:
				_downloader.cancel()
			if _sqlite_installer != null:
				_sqlite_installer.cancel()
		)
		box.add_child(cancel)
		_import_popup.add_child(box)
		add_child(_import_popup)
	_import_msg.text = message
	_import_bar.value = 0.0
	_import_popup.popup_centered()


func _on_import_progress(ratio: float, message: String) -> void:
	if _import_bar != null:
		_import_bar.value = ratio
		_import_msg.text = message


func _on_import_finished(summary: Dictionary) -> void:
	if _importer != null:
		_importer.wait()
		_importer = null
	if _import_popup != null:
		_import_popup.hide()
	for error: String in summary.errors:
		push_error("Kickdot package import: %s" % error)

	var root: String = ProjectSettings.get_setting(
		SKPartLibrary.SETTING_SCAN_ROOT, SKPartLibrary.DEFAULT_SCAN_ROOT)
	# Point the dependent path settings at what was just imported so a non-default
	# asset root works without manual setting edits.
	if summary.db:
		_set_setting(SKDatabase.SETTING_DB_PATH, root.path_join("db/side_kick_data.db"))
	if int(summary.textures) > 0:
		_set_setting(SKColorEngine.SETTING_TEXTURES_DIR, root.path_join("textures"))
	if summary.base_model:
		_set_setting(SKCharacterBuilder.SETTING_BASE_MODEL, root.path_join("meshes/SK_BaseModel.fbx"))

	if Engine.is_editor_hint():
		# The editor may already be scanning (regained focus after the file dialog);
		# piling a second scan on top feeds "Task 'reimport' already exists" noise.
		var filesystem := EditorInterface.get_resource_filesystem()
		if not filesystem.is_scanning():
			filesystem.scan()
	refresh()

	if summary.cancelled:
		_status.text = "Import cancelled."
	elif int(summary.files) == 0:
		_status.text = "No Sidekick assets found in the selected package(s)."
	else:
		var bits := PackedStringArray()
		if int(summary.meshes) > 0:
			bits.append("%d meshes" % int(summary.meshes))
		if int(summary.textures) > 0:
			bits.append("%d textures" % int(summary.textures))
		if int(summary.characters) > 0:
			bits.append("%d characters" % int(summary.characters))
		if summary.db:
			bits.append("database")
		var suffix := " · %d errors - see Output" % (summary.errors as Array).size() \
			if not (summary.errors as Array).is_empty() else ""
		# Steer the user to whichever package is still missing for a working setup.
		if _library.part_count() == 0:
			suffix += ". Next: import your Synty Store content packs (e.g. Starter) for parts"
		elif not summary.db and not _database.is_open():
			suffix += ". Next: the database is still missing - use Download Tool + Database"
		elif not summary.base_model and not FileAccess.file_exists(ProjectSettings.get_setting(
				SKCharacterBuilder.SETTING_BASE_MODEL, SKCharacterBuilder.DEFAULT_BASE_MODEL)):
			suffix += ". Next: the base model is still missing - use Download Tool + Database"
		_status.text = "Imported %d files (%s) into %s%s. Godot may still be importing meshes." \
			% [int(summary.files), ", ".join(bits), root, suffix]


func _notification(what: int) -> void:
	# The worker thread must be joined even if the dock dies mid-import
	# (e.g. the plugin is disabled while a package extracts).
	if what == NOTIFICATION_PREDELETE and _importer != null:
		_importer.cancel()
		_importer.wait()
		_importer = null


## Builds a fresh export character from the bound node's recipe (or the current dock
## state). WYSIWYG with a baked StandardMaterial3D - the glTF exporter cannot convert
## the live ShaderMaterial (colors would vanish), and a baked scene must not depend on
## the addon's palette shader. Returns null (with _status set) when there is nothing
## to export or the build fails.
func _build_export_character() -> Node3D:
	var recipe: SKRecipe
	var cells: Array
	if _bound_valid() and not _bound.get_recipe().parts.is_empty():
		recipe = _bound.get_recipe()
		cells = _bound.color_cells
	else:
		# No character bound, or a bound node with an empty recipe (e.g. added
		# manually via Create Node): fall back to the dock's current state.
		recipe = _current_recipe()
		cells = _bake_color_cells(recipe)
	if recipe.parts.is_empty():
		_status.text = "Nothing to export - select a character or pick parts first."
		return null
	var colors := SKColorEngine.new()
	var builder := SKCharacterBuilder.new(_library, null)
	if colors.setup():
		colors.apply_cells(cells)
		builder.material_override = colors.bake_standard_material()
	var character := builder.build(recipe)
	if character == null:
		_status.text = "Export build failed - see Output."
		return null
	if character.find_children("*", "MeshInstance3D", true, false).is_empty():
		_status.text = "Export produced no meshes (%d parts in recipe, %d in library) - see Output." % [
			recipe.parts.size(), _library.part_count()]
		character.free()
		return null
	return character


## Exports the bound character (or the current dock state) as a GLB.
func export_glb(path: String) -> void:
	var character := _build_export_character()
	if character == null:
		return
	var mesh_count := character.find_children("*", "MeshInstance3D", true, false).size()
	# In the editor, the glTF exporter skips nodes without an owner (it treats them as
	# editor-internal, like preview gizmos) - own everything so the export is complete.
	_own_recursive(character, character)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_scene(character, state)
	if error == OK:
		error = document.write_to_filesystem(state, path)
	character.free()
	_status.text = "Exported %d meshes to %s" % [mesh_count, path] if error == OK \
		else "Export failed (%s)" % error_string(error)


## Bakes the bound character (or the current dock state) to a plain Godot scene: a
## static Node3D/Skeleton3D/meshes snapshot with the baked material, preserving bone
## poses and blend-shape weights. No Kickdot script, shader, database or cache
## dependency - part meshes stay references to their imported FBX resources, and the
## generated palette material/texture is embedded in the file.
func export_scene(path: String) -> void:
	var character := _build_export_character()
	if character == null:
		return
	var mesh_count := character.find_children("*", "MeshInstance3D", true, false).size()
	_strip_generated_meta(character)
	_own_recursive(character, character)
	var packed := PackedScene.new()
	var error := packed.pack(character)
	if error == OK:
		error = ResourceSaver.save(packed, path)
	character.free()
	if error == OK:
		_status.text = "Baked %d meshes to %s" % [mesh_count, path]
		if Engine.is_editor_hint():
			EditorInterface.get_resource_filesystem().scan()
	else:
		_status.text = "Bake failed (%s)" % error_string(error)


## The baked scene is a plain snapshot - remove the rebuild-bookkeeping meta so the
## nodes would never be mistaken for regenerable content.
static func _strip_generated_meta(node: Node) -> void:
	if node.has_meta(SKCharacterBuilder.GENERATED_META):
		node.remove_meta(SKCharacterBuilder.GENERATED_META)
	for child in node.get_children():
		_strip_generated_meta(child)


func _own_recursive(node: Node, owner_node: Node) -> void:
	if node != owner_node:
		node.owner = owner_node
	for child in node.get_children():
		_own_recursive(child, owner_node)


func _load_recipe_file(path: String) -> void:
	var recipe := SKRecipe.load_from_file(path)
	if recipe == null:
		return
	# A loaded file carries no preset selections, and its colors travel in the recipe
	# rows - empty preset dictionaries clear those dropdowns so they don't override.
	_binding = true
	_restore_ui(recipe, {}, 0, {})
	_binding = false
	_schedule_apply(true)
	_status.text = "Loaded '%s' (%d parts)" % [recipe.name, recipe.parts.size()]
	_warn_missing_parts()


# ---------------------------------------------------------------- building

func _current_recipe() -> SKRecipe:
	var recipe := SKRecipe.new()
	recipe.name = _recipe.name
	recipe.species_id = _selected_species_id()
	recipe.body_type_value = _body_type_slider.value
	recipe.body_size_value = _body_size_slider.value
	recipe.muscle_value = _muscle_slider.value
	recipe.color_rows = _collect_color_rows()
	for type: int in _part_pickers:
		var picker: OptionButton = _part_pickers[type]
		if picker.selected > 0:
			recipe.set_part(picker.get_item_text(picker.selected))
	# Parts absent from the project stay in the recipe (lossless round-trip) unless the
	# user has since picked an available part for that slot.
	for entry in _missing_parts:
		var type := int(entry.get("part_type", 0))
		if type == 0 or recipe.get_part(type).is_empty():
			recipe.parts.append(entry.duplicate())
	return recipe


## Colors come from the selected color presets per group; a loaded .sk recipe's rows
## serve as the base layer beneath them.
func _collect_color_rows() -> Array[Dictionary]:
	var by_property: Dictionary = {}
	for row in _recipe.color_rows:
		by_property[row.property_id] = row
	if _database.is_open():
		for group: int in _color_pickers:
			var picker: OptionButton = _color_pickers[group]
			if picker.selected <= 0:
				continue
			var preset_id := picker.get_item_id(picker.selected)
			for row in _database.get_color_preset_rows(preset_id):
				var property_id := int(row.ptr_color_property)
				by_property[property_id] = {
					"property_id": property_id,
					"colors": { SKEnums.ColorType.MAIN_COLOR: SKColorEngine.parse_hex(str(row.color)) },
				}
	# Per-property custom edits (Colors tab swatches) overlay the presets.
	for property_id: int in _custom_colors:
		by_property[property_id] = {
			"property_id": property_id,
			"colors": { SKEnums.ColorType.MAIN_COLOR: _custom_colors[property_id] },
		}
	var rows: Array[Dictionary] = []
	for key: int in by_property:
		rows.append(by_property[key])
	return rows


## The dialog behind the show_missing_parts_warning setting: a loaded recipe may
## reference parts from packs that aren't imported. They survive round-trips (see
## _missing_parts) but can't be built or edited until their pack is imported.
func _warn_missing_parts() -> void:
	if _missing_parts.is_empty() \
			or not ProjectSettings.get_setting("kickdot/options/show_missing_parts_warning", true):
		return
	var names := PackedStringArray()
	for entry in _missing_parts:
		names.append(str(entry.name))
	var dialog := AcceptDialog.new()
	dialog.title = "Assets Missing"
	dialog.dialog_text = "The following parts could not be found in your project:\n%s\n\n" % "\n".join(names) \
		+ "They are kept in the recipe and will appear once their content pack is imported."
	EditorInterface.popup_dialog_centered(dialog)


# ---------------------------------------------------------------- live editing

## Walks the current editor selection for a SidekickCharacter (directly or as an
## ancestor of the selected node) and binds the dock to it.
func _on_selection_changed() -> void:
	for node in EditorInterface.get_selection().get_selected_nodes():
		var current: Node = node
		while current != null:
			if current is SidekickCharacter:
				if current != _bound:
					_bind(current)
				return
			current = current.get_parent()
	if _bound != null:
		_bound = null
		_status.text = "No character selected."


## Binds a character node: restores the dock UI from its stored recipe and state.
func _bind(character: SidekickCharacter) -> void:
	_bound = character
	_binding = true
	_restore_ui(character.get_recipe(), character.part_preset_ids,
		int(character.body_shape_preset_id), character.color_preset_ids)
	_binding = false
	_custom_colors.clear()
	_color_panel_dirty = true
	if _tabs.get_current_tab_control().name == "Colors":
		_populate_color_panel()
	_status.text = "Editing: %s" % character.name
	if not _missing_parts.is_empty():
		_status.text += " - %d parts missing from the project" % _missing_parts.size()


## Restores every dock control from a recipe plus the preset selections the recipe
## can't express (presets are collections of parts, so the parts alone can't say
## which preset produced them - the node stores the ids next to the recipe).
## Callers must set _binding around this so no apply is scheduled mid-restore.
func _restore_ui(recipe: SKRecipe, part_presets: Dictionary, body_shape_id: int,
		color_presets: Dictionary) -> void:
	_recipe = recipe
	# Species first: it decides what the preset and part dropdowns offer. Repopulating
	# is only needed when it actually changes - the populates run per-preset database
	# queries, and binding happens on every scene selection change.
	var species_changed := _selected_species_id() != recipe.species_id
	_select_option_by_id(_species_options, recipe.species_id)
	_species_options_parts.select(_species_options.selected)
	if species_changed:
		# Clearing first stops _populate_part_pickers from carrying the previously
		# bound character's selections into the new lists.
		for picker: OptionButton in _part_pickers.values():
			picker.select(0)
		_populate_preset_pickers()
		_populate_part_pickers()
		_populate_color_pickers()

	_body_type_slider.value = recipe.body_type_value
	_body_size_slider.value = recipe.body_size_value
	_muscle_slider.value = recipe.muscle_value
	_select_option_by_id(_body_shape_picker, body_shape_id)
	for group: int in _preset_pickers:
		_select_option_by_id(_preset_pickers[group], _stored_id(part_presets, group))
	for picker: OptionButton in _part_pickers.values():
		picker.select(0)
	for entry in recipe.parts:
		_select_part_in_picker(entry.name)
	_missing_parts = recipe.parts.filter(
		func(entry: Dictionary) -> bool: return not _library.has_part(entry.name))
	for group: int in _color_pickers:
		_select_option_by_id(_color_pickers[group], _stored_id(color_presets, group))
	# Refresh the Wrap slot's enabled state without letting it auto-pick a wrap, which
	# would edit the very state being restored.
	_update_wrap_state(false)


## Selects the item carrying `id`, falling back to the leading "- none -" entry.
static func _select_option_by_id(picker: OptionButton, id: int) -> void:
	for i in picker.item_count:
		if picker.get_item_id(i) == id:
			picker.select(i)
			return
	picker.select(0)


## Reads an int keyed by group from stored dock state. Dictionary keys survive scene
## serialization as ints, but .tscn round-trips of older scenes can yield strings.
static func _stored_id(source: Dictionary, group: int) -> int:
	return int(source.get(group, source.get(str(group), 0)))


## Schedules a debounced apply to the bound character. rebuild=true replaces the
## generated meshes; rebuild=false only refreshes blend shape values (slider drags).
func _schedule_apply(rebuild: bool) -> void:
	if _binding or not Engine.is_editor_hint():
		return
	if rebuild:
		_update_wrap_state()
	# Any change can affect swatch colors or which palette cells are in use.
	_color_panel_dirty = true
	if not _bound_valid():
		return
	_rebuild_pending = _rebuild_pending or rebuild
	if _apply_pending:
		return
	_apply_pending = true
	get_tree().create_timer(0.25).timeout.connect(_apply_now)


func _apply_now() -> void:
	_apply_pending = false
	var rebuild := _rebuild_pending
	_rebuild_pending = false
	if not _bound_valid():
		return

	var recipe := _current_recipe()
	recipe.name = String(_bound.name)

	var before := _bound_state()

	# The node stores the seed (recipe + baked palette cells) and builds itself; the
	# generated children stay unowned so the scene file never embeds mesh data.
	_bound.recipe_text = recipe.to_text()
	_bound.color_preset_ids = _snapshot_color_preset_ids()
	_bound.part_preset_ids = _snapshot_part_preset_ids()
	_bound.body_shape_preset_id = _body_shape_picker.get_item_id(_body_shape_picker.selected) \
		if _body_shape_picker.selected > 0 else 0
	_bound.color_cells = _bake_color_cells(recipe)
	# Custom color edits are now folded into the recipe, which becomes the dock's base
	# state - presets picked later overwrite folded customs by property, like Unity.
	_recipe = recipe
	_custom_colors.clear()

	_register_edit_undo(before)

	if rebuild:
		if not _bound.rebuild(_library):
			_status.text = "Rebuild failed - see Output."
			return
		var scene_root := EditorInterface.get_edited_scene_root()
		if scene_root != null:
			_persist_generated(_bound, scene_root)
	else:
		SKCharacterBuilder.apply_body_blend_shapes_to(
			_bound, recipe.body_type_value, recipe.body_size_value, recipe.muscle_value)
		# Light path: colors repaint without a mesh rebuild.
		_bound.repaint_colors()

	if Engine.is_editor_hint():
		EditorInterface.mark_scene_as_unsaved()
	_status.text = "Editing: %s (updated)" % _bound.name
	if _color_panel_dirty and _tabs.get_current_tab_control().name == "Colors":
		_populate_color_panel()


# ---------------------------------------------------------------- undo / redo

## Snapshot of the bound node's stored character state - the unit of undo/redo.
func _bound_state() -> Dictionary:
	return {
		"recipe_text": _bound.recipe_text,
		"color_preset_ids": _bound.color_preset_ids.duplicate(),
		"part_preset_ids": _bound.part_preset_ids.duplicate(),
		"body_shape_preset_id": int(_bound.body_shape_preset_id),
		"color_cells": _bound.color_cells.duplicate(true),
	}


## Registers the edit that _apply_now just committed with the editor's undo history,
## anchored to the bound node's scene. Absolute before/after snapshots make merged
## actions (MERGE_ENDS) collapse a slider drag into one entry.
func _register_edit_undo(before: Dictionary) -> void:
	if not Engine.is_editor_hint():
		return
	var after := _bound_state()
	if before.hash() == after.hash():
		return
	var action := _describe_edit(before, after)
	var undo := EditorInterface.get_editor_undo_redo()
	undo.create_action(action[0], action[1], _bound)
	undo.add_do_method(self, "_restore_bound_state", _bound, after)
	undo.add_undo_method(self, "_restore_bound_state", _bound, before)
	undo.commit_action(false)  # the edit is already applied


## Action name + merge mode for an edit. Continuous edits (body sliders, color
## tweaks) merge so a drag is one undo step; structural edits stay separate.
func _describe_edit(before: Dictionary, after: Dictionary) -> Array:
	var old_recipe := SKRecipe.from_text(String(before.recipe_text))
	var new_recipe := SKRecipe.from_text(String(after.recipe_text))
	if old_recipe == null or new_recipe == null:
		return ["Edit Sidekick Character", UndoRedo.MERGE_DISABLE]
	if old_recipe.species_id != new_recipe.species_id \
			or str(old_recipe.parts) != str(new_recipe.parts):
		return ["Edit Sidekick Parts", UndoRedo.MERGE_DISABLE]
	if old_recipe.body_type_value != new_recipe.body_type_value \
			or old_recipe.body_size_value != new_recipe.body_size_value \
			or old_recipe.muscle_value != new_recipe.muscle_value:
		return ["Adjust Sidekick Body", UndoRedo.MERGE_ENDS]
	return ["Adjust Sidekick Colors", UndoRedo.MERGE_ENDS]


## Applies a stored character state back to the node - the execution target of
## undo/redo actions. Rebuilds the node and, when it is the bound one, restores the
## dock UI from it (_bind sets _binding, so no re-registration happens).
func _restore_bound_state(character: SidekickCharacter, state: Dictionary) -> void:
	if character == null or not is_instance_valid(character) or not character.is_inside_tree():
		return
	character.recipe_text = String(state.recipe_text)
	character.color_preset_ids = state.color_preset_ids.duplicate()
	character.part_preset_ids = (state.part_preset_ids as Dictionary).duplicate()
	character.body_shape_preset_id = int(state.body_shape_preset_id)
	character.color_cells = state.color_cells.duplicate(true)
	if character.rebuild(_library) and Engine.is_editor_hint():
		var scene_root := EditorInterface.get_edited_scene_root()
		if scene_root != null:
			_persist_generated(character, scene_root)
	if character == _bound:
		_bind(character)


## Resolves the recipe's color rows to palette cells (u, v, color) via the database,
## so the node can rebuild anywhere without database access.
func _bake_color_cells(recipe: SKRecipe) -> Array[Dictionary]:
	var cells: Array[Dictionary] = []
	if not _database.is_open():
		return cells
	var properties := {}
	for prop in _database.get_color_properties():
		properties[int(prop.id)] = prop
	for row in recipe.color_rows:
		var prop: Dictionary = properties.get(row.property_id, {})
		if prop.is_empty():
			continue
		var colors: Dictionary = row.get("colors", {})
		if not colors.has(SKEnums.ColorType.MAIN_COLOR):
			continue
		cells.append({ "u": int(prop.u), "v": int(prop.v), "color": colors[SKEnums.ColorType.MAIN_COLOR] })
	return cells


func _on_slider_changed(_value: float) -> void:
	if _binding or not _bound_valid():
		return
	# Immediate feedback while dragging; the debounced apply persists the recipe text.
	SKCharacterBuilder.apply_body_blend_shapes_to(
		_bound, _body_type_slider.value, _body_size_slider.value, _muscle_slider.value)
	_schedule_apply(false)


func _snapshot_color_preset_ids() -> Dictionary:
	var ids := {}
	for group: int in _color_pickers:
		var picker: OptionButton = _color_pickers[group]
		ids[group] = picker.get_item_id(picker.selected) if picker.selected > 0 else 0
	return ids


func _snapshot_part_preset_ids() -> Dictionary:
	var ids := {}
	for group: int in _preset_pickers:
		var picker: OptionButton = _preset_pickers[group]
		ids[group] = picker.get_item_id(picker.selected) if picker.selected > 0 else 0
	return ids


func _on_new_character() -> void:
	var scene_root := EditorInterface.get_edited_scene_root()
	if scene_root == null:
		_status.text = "Open a scene first."
		return
	var character := SidekickCharacter.new()
	character.name = "SidekickCharacter"
	if Engine.is_editor_hint():
		# Undoable creation; the follow-up _apply_now registers the initial recipe as
		# its own action, so undo peels the character back to empty, then removes it.
		var undo := EditorInterface.get_editor_undo_redo()
		undo.create_action("Create Sidekick Character", UndoRedo.MERGE_DISABLE, scene_root)
		undo.add_do_method(scene_root, "add_child", character, true)
		undo.add_do_property(character, "owner", scene_root)
		undo.add_do_reference(character)
		undo.add_undo_method(scene_root, "remove_child", character)
		undo.commit_action()
	else:
		scene_root.add_child(character, true)
		character.owner = scene_root
	_bound = character
	_rebuild_pending = true
	_apply_now()
	var selection := EditorInterface.get_selection()
	selection.clear()
	selection.add_node(character)
	_status.text = "Editing: %s" % character.name


## Makes the generated content persistent and visible in the Scene dock. The skeleton
## is always owned (animation setups need it saved). Generated meshes are owned too
## when the option is on - their mesh/skin resources are first saved to the binary
## resource cache so the scene file stores references, not embedded vertex data.
func _persist_generated(character: SidekickCharacter, scene_root: Node) -> void:
	var own_meshes: bool = ProjectSettings.get_setting("kickdot/build/own_generated_meshes", true)
	# The character may live in a different open scene than the active tab (debounced
	# applies can fire after a tab switch) - its own owner is the correct root.
	if character.owner != null:
		scene_root = character.owner
	for child in character.get_children():
		if child is Skeleton3D:
			if child.owner == null:
				child.owner = scene_root
			for mesh_instance in child.get_children():
				if mesh_instance is MeshInstance3D and mesh_instance.has_meta(SKCharacterBuilder.GENERATED_META):
					if own_meshes:
						# Own only file-backed meshes: an owned mesh without a cache
						# path would be embedded as megabytes of text in the scene.
						if SKResourceCache.persist_mesh_instance(mesh_instance):
							mesh_instance.owner = scene_root
						else:
							mesh_instance.owner = null
							_status.text = "Mesh cache write failed - meshes stay unsaved this session (see Output)."
					elif mesh_instance.owner != null:
						mesh_instance.owner = null
		elif child is AnimationPlayer and child.has_meta(SKCharacterBuilder.GENERATED_META):
			if own_meshes and child.owner == null:
				child.owner = scene_root


## Paints the recipe's color rows into the palette maps.
func _apply_recipe_colors(colors: SKColorEngine, recipe: SKRecipe) -> void:
	if recipe.color_rows.is_empty() or not _database.is_open():
		return
	var properties := {}
	for prop in _database.get_color_properties():
		properties[int(prop.id)] = prop
	var rows: Array = []
	for row in recipe.color_rows:
		var prop: Dictionary = properties.get(row.property_id, {})
		if prop.is_empty():
			continue
		rows.append({ "property": { "u": int(prop.u), "v": int(prop.v) }, "colors": row.colors })
	colors.apply_rows(rows)
