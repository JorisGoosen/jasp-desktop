import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import JASP.Controls	as JaspControls
import JASP

// Top-of-datapanel window for the shown dataset (replaces the old bottom
// ComputeDataSetPanel): a description field, the dataset type (Data / R code /
// Constructor / the recipes Long-to-wide, Wide-to-long, Merge datasets), and the
// matching editor pane. Opened and closed via the dataset tab button
// (MainWindow::dataSetWindowVisible).

FocusScope
{
	id:						dataSetWindow

	function close()
	{
		mainWindow.dataSetWindowVisible = false
	}

	// Plain close: everything here is apply-driven (rCode only changes on Apply),
	// so unlike the FilterWindow there is nothing to save/discard on close.
	function requestClose()
	{
		close()
	}

	readonly property var		workspace:			dataSetPackage && dataSetPackage.workspace ? dataSetPackage.workspace : null
	readonly property var		shownDataSet:		workspace ? workspace.shownDataSet : null
	readonly property int		currentType:		shownDataSet ? shownDataSet.dataSetType : -1
	readonly property bool		isComputed:			shownDataSet && currentType !== computedDataSetTypeNotComputed

	//Collapsed = only the header strip is shown (the tab bar above the window also opens and
	//closes it, so this is just for peeking at the data without losing the pane).
	property bool				collapsed:			false
	property real				expandedHeight:		-1

	function toggleCollapsed()
	{
		collapsed = !collapsed

		//The window lives in the DataPanel's SplitView (as dataSetLoader's item): collapse
		//shrinks the pane to its header strip, expanding restores the previous height.
		var loader = parent
		if(loader && loader.SplitView)
		{
			if(collapsed)
			{
				expandedHeight = loader.SplitView.preferredHeight
				loader.SplitView.preferredHeight = contentHeader.height + 2 * jaspTheme.generalAnchorMargin
			}
			else if(expandedHeight > 0)
				loader.SplitView.preferredHeight = expandedHeight
		}
	}

	//The shared input-filter row serves every single-input type; the merge pane manages
	//its own inputs instead (its first input becomes the hidden run anchor).
	readonly property bool		usesSharedInputFilter:	isComputed && currentType !== computedDataSetTypeMerge
	readonly property int		currentInputFilterId:
	{
		var parsed = parseInt(inputDropDown.currentValue)
		return isNaN(parsed) ? -1 : parsed
	}
	readonly property var		inputColumns:	usesSharedInputFilter && currentInputFilterId >= 0
								? workspace.dataSetColumnNamesByFilter(currentInputFilterId) : []

	//Recipe state, restored from constructorJson ("{"recipe": ..., "params": {...}}") on sync.
	property var	longToWideParams:	({ idColumns: [], conditionColumns: [], measureColumns: [], renames: ({}) })
	property var	wideToLongParams:	({ idColumns: [], measureGroups: [], keyColumnName: "condition" })
	property var	mergeParams:		({ inputs: [], joins: [] })
	property string	recipeError:		""

	// exposed for the QML tests (tst_datasetwindow.qml)
	property alias dataSetTypeDropDown:	dataSetTypeDropDown
	property alias descriptionField:	descriptionField
	property alias dataSetConstructor:	dataSetConstructor
	property alias codeEditRectangle:	codeEditRectangle
	property alias codeEdit:			codeEdit

// A compact multi-select column checklist for the recipe panes. `selected` is an
// array of column names; toggles travel through changed() so the params stay the
// single source of truth (and the binding on `selected` never breaks).
component RecipeColumnCheckList: ColumnLayout
{
	id:				checkRoot

	property string	listTitle:		""
	property var	options:		[]
	property var	selected:		[]
	signal changed(var selection)

	spacing:		2 * jaspTheme.uiScale

	Text
	{
		text:			checkRoot.listTitle
		font:			jaspTheme.font
		color:			jaspTheme.textEnabled
	}

	Repeater
	{
		model:	checkRoot.options

		CheckBox
		{
			required property string modelData

			font:		jaspTheme.font
			text:		modelData
			checked:	checkRoot.selected.indexOf(modelData) >= 0

			onToggled:
			{
				var next = checkRoot.selected.slice()
				var at = next.indexOf(modelData)
				if(checked)
				{
					if(at < 0) next.push(modelData)
				}
				else if(at >= 0)
					next.splice(at, 1)

				checkRoot.changed(next)
			}
		}
	}
}

	function applyDataSet()
	{
		if(!shownDataSet || !isComputed)
			return false

		switch(shownDataSet.dataSetType)
		{
		case computedDataSetTypeRCode:
			shownDataSet.rCode = codeEdit.text
			return true
		case computedDataSetTypeConstructorCode:
			dataSetConstructor.forceActiveFocus()
			dataSetConstructor.checkAndApply()	//writes back through onApplyRequested when complete
			return true
		case computedDataSetTypeLongToWide:	return applyRecipe("longToWide", buildLongToWideParams())
		case computedDataSetTypeWideToLong:
			if(wideToLongLevels() === null)
			{
				recipeError = qsTr("The measure groups do not share the same levels: every group needs one column per measurement occasion, derived from a shared name prefix.")
				return false
			}
			return applyRecipe("wideToLong", buildWideToLongParams())
		case computedDataSetTypeMerge:
			if(mergePane.warning !== "")
			{
				recipeError = mergePane.warning
				return false
			}
			return applyRecipe("merge", buildMergeParams())
		}

		return false
	}

	function bareRefs(names)
	{
		//All recipe columns of the primary input are bare (the run's own slice).
		var out = []
		for(var i = 0; i < names.length; i++)
			out.push({ columnName: names[i] })
		return out
	}

	function buildLongToWideParams()
	{
		return {
			idColumns:			bareRefs(longToWideParams.idColumns),
			conditionColumns:	bareRefs(longToWideParams.conditionColumns),
			measureColumns:		bareRefs(longToWideParams.measureColumns),
			renames:			longToWideParams.renames
		}
	}

	//The value name + levels of a measure group are derived from its column names: the longest
	//common prefix (minus a trailing separator) is the value column's name, the remainders are
	//the levels ("RT_pre","RT_post" -> value "RT", levels "pre","post").
	function deriveGroupMeta(columns)
	{
		if(!columns.length)
			return { valueName: "", levels: [] }

		var prefix = columns[0]
		for(var i = 1; i < columns.length; i++)
		{
			var j = 0
			while(j < prefix.length && j < columns[i].length && prefix.charAt(j) === columns[i].charAt(j)) j++
			prefix = prefix.substring(0, j)
		}

		if(prefix.length && /[_.-]/.test(prefix.charAt(prefix.length - 1)))
			prefix = prefix.substring(0, prefix.length - 1)

		var valueName = prefix.length ? prefix : columns[0]

		var levels = []
		for(var k = 0; k < columns.length; k++)
		{
			var column = columns[k]
			levels.push(column.length > valueName.length && column.substring(0, valueName.length) === valueName
						? column.substring(valueName.length).replace(/^[_.-]/, "")
						: column)
		}

		return { valueName: valueName, levels: levels }
	}

	function wideToLongLevels()
	{
		//All groups must span the same levels; the first group's derivation is the reference.
		var derived = null
		for(var g = 0; g < wideToLongParams.measureGroups.length; g++)
		{
			var meta = deriveGroupMeta(wideToLongParams.measureGroups[g].columns)
			if(!derived)
				derived = meta
			else if(meta.levels.join("\u0001") !== derived.levels.join("\u0001"))
				return null	//mismatch: the pane blocks the apply with a message
		}
		return derived
	}

	function buildWideToLongParams()
	{
		var derived = wideToLongLevels()
		var groups = []
		for(var g = 0; g < wideToLongParams.measureGroups.length; g++)
		{
			var meta = deriveGroupMeta(wideToLongParams.measureGroups[g].columns)
			groups.push({ measureColumns: bareRefs(wideToLongParams.measureGroups[g].columns), valueColumnName: meta.valueName })
		}

		return {
			idColumns:		bareRefs(wideToLongParams.idColumns),
			measureGroups:	groups,
			levels:			derived ? derived.levels : [],
			keyColumnName:	wideToLongParams.keyColumnName
		}
	}

	function buildMergeParams()
	{
		var inputs = []
		var joins = []
		for(var i = 0; i < mergeParams.inputs.length; i++)
		{
			var input = mergeParams.inputs[i]
			var stamp = null
			if(i > 0 && input.filterId >= 0)
				stamp = workspace.filterInfo(input.filterId)	//foreign inputs are stamped qualified refs

			var keyColumns = []
			for(var k = 0; k < input.keys.length; k++)
				keyColumns.push(stamp ? { columnName: input.keys[k], dataSetTitle: stamp.dataSetTitle, filterName: stamp.filterName }
										: { columnName: input.keys[k] })

			var columns = []
			for(var c = 0; c < input.columns.length; c++)
				columns.push(stamp ? { columnName: input.columns[c], dataSetTitle: stamp.dataSetTitle, filterName: stamp.filterName }
									: { columnName: input.columns[c] })

			inputs.push({ keyColumns: keyColumns, columns: columns })
			if(i > 0)
				joins.push({ type: input.joinType })
		}

		return { inputs: inputs, joins: joins }
	}

	function applyRecipe(recipeName, params)
	{
		if(!shownDataSet)
			return false

		var request = JSON.stringify({ recipe: recipeName, params: params })
		var result = workspace.generateRecipeRCode(request)

		if(result.error !== undefined)
		{
			recipeError = result.error
			return false
		}

		recipeError = ""
		shownDataSet.constructorJson	= request
		shownDataSet.rCode				= result.code
		return true
	}

	function syncFromShown()
	{
		descriptionField.text	= shownDataSet ? shownDataSet.description : ""
		codeEdit.text			= shownDataSet ? shownDataSet.rCode : ""
		syncRecipeState()
	}

	function syncRecipeState()
	{
		longToWideParams	= ({ idColumns: [], conditionColumns: [], measureColumns: [], renames: ({}) })
		wideToLongParams	= ({ idColumns: [], measureGroups: [], keyColumnName: "condition" })
		mergeParams			= ({ inputs: [], joins: [] })
		recipeError			= ""

		if(!shownDataSet)
			return

		try
		{
			var stored = JSON.parse(shownDataSet.constructorJson)
			if(stored.recipe === "longToWide")			longToWideParams	= stored.params
			else if(stored.recipe === "wideToLong")		wideToLongParams	= stored.params
			else if(stored.recipe === "merge")			mergeParams			= stored.params
		}
		catch (e) {}	//constructorJson of the other types (or garbage): defaults
	}

	Connections
	{
		target:					workspace

		function onShownDataSetChanged()
		{
			dataSetWindow.syncFromShown()

			if(!dataSetWindow.shownDataSet)	//the shown dataset was deleted
				dataSetWindow.close()
		}
	}

	//The run chain can set rCode behind our back (dependent-dataset cascade, constructor
	//apply): keep the R editor in sync so switching to "R code" shows the current code.
	Connections
	{
		target:					shownDataSet

		function onRCodeChanged()
		{
			if(shownDataSet)
				codeEdit.text = shownDataSet.rCode
		}

		function onDataSetTypeChanged()
		{
			dataSetWindow.syncRecipeState()
		}
	}

	Component.onCompleted:	syncFromShown()

	Rectangle
	{
		anchors.fill:	parent
		color:			jaspTheme.uiBackground
		border.color:	jaspTheme.uiBorder
		border.width:	1
		z:				-100
	}

	ColumnLayout
	{
		id:						content
		anchors.fill:			parent
		anchors.margins:		jaspTheme.generalAnchorMargin
		spacing:				6 * jaspTheme.uiScale

		// ---------- header (stays visible when collapsed) ----------
		RowLayout
		{
			id:					contentHeader
			Layout.fillWidth:	true

			Text
			{
				Layout.fillWidth:	true
				text:				shownDataSet ? qsTr("Dataset: ") + shownDataSet.title : qsTr("Dataset")
				font:				jaspTheme.fontGroupTitle
				color:				jaspTheme.textEnabled
				elide:				Text.ElideRight
			}

			JaspControls.MenuButton
			{
				id:					collapseButton
				height:				30 * preferencesModel.uiScale
				width:				height
				radius:				height
				iconSource:			jaspTheme.iconPath + "collapse.png"
				rotation:			dataSetWindow.collapsed ? 0 : 180
				onClicked:			dataSetWindow.toggleCollapsed()
				toolTip:			dataSetWindow.collapsed ? qsTr("Expand dataset window") : qsTr("Collapse dataset window")
			}

			JaspControls.MenuButton
			{
				id:					closeButton
				height:				30 * preferencesModel.uiScale
				width:				height
				radius:				height
				iconSource:			jaspTheme.iconPath + "collapse.png"
				onClicked:			dataSetWindow.close()
				toolTip:			qsTr("Close dataset window")
			}
		}

		// ---------- everything below the header collapses ----------
		ColumnLayout
		{
			id:						collapsibleContent
			Layout.fillWidth:		true
			Layout.fillHeight:		true
			visible:				!dataSetWindow.collapsed
			spacing:				6 * jaspTheme.uiScale

		// ---------- description ----------
		TextField
		{
			id:						descriptionField
			Layout.fillWidth:		true
			placeholderText:		qsTr("Description")
			selectByMouse:			true
			font:					jaspTheme.font
			color:					jaspTheme.textEnabled
			onEditingFinished:		if(shownDataSet && text !== shownDataSet.description) shownDataSet.description = text
		}

		// ---------- dataset type ----------
		JaspControls.DropDown
		{
			id:						dataSetTypeDropDown
			Layout.fillWidth:		true
			label:					qsTr("Dataset type")
			values:					workspace ? workspace.dataSetTypeOptions() : []
			currentValue:			shownDataSet ? shownDataSet.dataSetType : -1
			onValueChanged:
			{
				if(!shownDataSet)
					return

				//the dropdown hands values back as strings; the enum values are the ints
				var parsed = parseInt(currentValue)
				if(!isNaN(parsed) && parsed >= 0)
					workspace.setDataSetComputed(shownDataSet.name, parsed)
			}
		}

		// ---------- input filter (single-input computed types) ----------
		RowLayout
		{
			Layout.fillWidth:	true
			visible:			dataSetWindow.usesSharedInputFilter

			Text
			{
				text:			qsTr("Input filter")
				font:			jaspTheme.font
				color:			jaspTheme.textEnabled
			}

			JaspControls.DropDown
			{
				id:				inputDropDown
				Layout.fillWidth: true
				values:			workspace.inputFilterDropDownList
				startValue:		""
				currentValue:	shownDataSet && shownDataSet.defaultInputFilterId >= 0 ? String(shownDataSet.defaultInputFilterId) : ""
				onValueChanged:
				{
					if(shownDataSet && inputDropDown.currentValue.length > 0)
					{
						var filterId = parseInt(inputDropDown.currentValue)
						if(!isNaN(filterId) && filterId >= 0)
							shownDataSet.defaultInputFilterId = filterId
					}
				}
			}
		}

		// ---------- easy constructor (Constructor type) ----------
		ScriptConstructor
		{
			id:						dataSetConstructor
			Layout.fillWidth:		true
			Layout.fillHeight:		true
			visible:				dataSetWindow.currentType === computedDataSetTypeConstructorCode
			deferUntilVisible:		true
			clip:					true

			constructorJson:		shownDataSet ? shownDataSet.constructorJson : ""
			//The constructor runs against the INPUT dataset's slice, so its columns are the
			//bare names: the palette sources them from the picker catalog's context entries
			//(the bound columns model would be the shown OUTPUT dataset's - the generated code
			//cannot reference those at all).
			bareColumnsFromContext:	true
			contextFilterId:		shownDataSet && shownDataSet.defaultInputFilterId >= 0 ? shownDataSet.defaultInputFilterId : -1

			onApplyRequested: function(json, rCode)
			{
				if(!shownDataSet)
					return

				shownDataSet.constructorJson	= json
				shownDataSet.rCode				= rCode
			}
		}

		// ---------- R code (R code type) ----------
		Rectangle
		{
			id:						codeEditRectangle
			Layout.fillWidth:		true
			Layout.fillHeight:		true
			visible:				dataSetWindow.currentType === computedDataSetTypeRCode
			color:					jaspTheme.white
			border.color:			jaspTheme.grayLighter
			border.width:			1

			TextArea
			{
				id:					codeEdit
				anchors.fill:		parent
				anchors.margins:	2
				placeholderText:	qsTr("data.frame(x = someColumn * 2, y = anotherColumn)")
				selectByMouse:		true
				wrapMode:			TextArea.WrapAtWordBoundaryOrAnywhere
				color:				jaspTheme.textEnabled
				font:				jaspTheme.fontRCode

				JaspControls.RSyntaxHighlighterQuick
				{
					textDocument:	codeEdit.textDocument
				}

				Keys.onEnterPressed:  (event)=> {
										if((event.modifiers & Qt.ControlModifier) || (event.modifiers & Qt.MetaModifier))
										{
											applyButton.forceActiveFocus();
											dataSetWindow.applyDataSet();
										}
									  }
			}
		}

		// ---------- long to wide ----------
		ColumnLayout
		{
			id:					longToWidePane
			visible:			dataSetWindow.currentType === computedDataSetTypeLongToWide
			Layout.fillWidth:	true
			spacing:			6 * jaspTheme.uiScale

			RecipeColumnCheckList
			{
				listTitle:	qsTr("Id columns (one wide row per unique combination)")
				options:	dataSetWindow.inputColumns
				selected:	dataSetWindow.longToWideParams.idColumns
				onChanged:	(selection) => dataSetWindow.longToWideParams.idColumns = selection
			}

			RecipeColumnCheckList
			{
				listTitle:	qsTr("Condition columns (the levels become separate wide columns)")
				options:	dataSetWindow.inputColumns
				selected:	dataSetWindow.longToWideParams.conditionColumns
				onChanged:	(selection) => dataSetWindow.longToWideParams.conditionColumns = selection
			}

			RecipeColumnCheckList
			{
				listTitle:	qsTr("Measure columns (the values spread over the conditions)")
				options:	dataSetWindow.inputColumns
				selected:	dataSetWindow.longToWideParams.measureColumns
				onChanged:	(selection) => dataSetWindow.longToWideParams.measureColumns = selection
			}

			// preview of the generated wide columns; rename by editing the right-hand field
			Repeater
			{
				model:	longToWidePane.previewNames

				RowLayout
				{
					required property string modelData

					Text
					{
						text:			modelData
						font:			jaspTheme.fontCode
						color:			jaspTheme.textEnabled
					}

					TextField
					{
						Layout.fillWidth:	true
						font:				jaspTheme.font
						color:				jaspTheme.textEnabled
						placeholderText:	qsTr("Custom name")
						text:				dataSetWindow.longToWideParams.renames[modelData] !== undefined ? dataSetWindow.longToWideParams.renames[modelData] : ""
						onEditingFinished:
						{
							var renames = Object.assign({}, dataSetWindow.longToWideParams.renames)
							if(text === "" || text === modelData)	delete renames[modelData]
							else									renames[modelData] = text
							dataSetWindow.longToWideParams.renames = renames
						}
					}
				}
			}

			Text
			{
				Layout.fillWidth:	true
				visible:			longToWidePane.previewWarning !== ""
				wrapMode:			Text.Wrap
				font:				jaspTheme.font
				color:				jaspTheme.controlWarningTextColor
				text:				longToWidePane.previewWarning
			}

			readonly property var previewNames: {
				var names = []
				var conditions = dataSetWindow.longToWideParams.conditionColumns
				var measures = dataSetWindow.longToWideParams.measureColumns
				if(!conditions.length || !measures.length || dataSetWindow.currentInputFilterId < 0)
					return names

				//the levels of every condition column; a column without labels (e.g. scale)
				//cannot be enumerated, so the preview bows out with a warning
				var levelSets = []
				for(var c = 0; c < conditions.length; c++)
				{
					var labels = dataSetWindow.workspace.columnLabelsByFilter(dataSetWindow.currentInputFilterId, conditions[c])
					if(!labels.length)
						return names
					levelSets.push(labels)
				}

				//cartesian product of the condition levels, joined with "_"
				var combos = [""]
				for(var s = 0; s < levelSets.length; s++)
				{
					var next = []
					for(var combo = 0; combo < combos.length; combo++)
						for(var level = 0; level < levelSets[s].length; level++)
							next.push(combos[combo].length ? combos[combo] + "_" + levelSets[s][level] : levelSets[s][level])
					combos = next
				}

				for(var m = 0; m < measures.length; m++)
					for(var combo2 = 0; combo2 < combos.length; combo2++)
						names.push(measures[m] + "." + combos[combo2])
				return names
			}

			readonly property string previewWarning: {
				var conditions = dataSetWindow.longToWideParams.conditionColumns
				if(!conditions.length || dataSetWindow.currentInputFilterId < 0)
					return ""
				for(var c = 0; c < conditions.length; c++)
					if(!dataSetWindow.workspace.columnLabelsByFilter(dataSetWindow.currentInputFilterId, conditions[c]).length)
						return qsTr("Condition columns need levels (nominal or ordinal) to preview the wide column names; the conversion itself runs on the data's values.")
				return ""
			}
		}

		// ---------- wide to long ----------
		ColumnLayout
		{
			id:					wideToLongPane
			visible:			dataSetWindow.currentType === computedDataSetTypeWideToLong
			Layout.fillWidth:	true
			spacing:			6 * jaspTheme.uiScale

			RecipeColumnCheckList
			{
				listTitle:	qsTr("Id columns (kept as they are)")
				options:	dataSetWindow.inputColumns
				selected:	dataSetWindow.wideToLongParams.idColumns
				onChanged:	dataSetWindow.wideToLongParams.idColumns = selected
			}

			Repeater
			{
				model:	dataSetWindow.wideToLongParams.measureGroups.length

				RowLayout
				{
					required property int index

					ColumnLayout
					{
						RecipeColumnCheckList
						{
							listTitle:	{
								var meta = dataSetWindow.deriveGroupMeta(dataSetWindow.wideToLongParams.measureGroups[index].columns)
								return meta.valueName.length ? qsTr("Measure columns of '%1' (levels: %2)").arg(meta.valueName).arg(meta.levels.join(", "))
																: qsTr("Measure columns (group %1)").arg(index + 1)
							}
							options:	dataSetWindow.inputColumns
							selected:	dataSetWindow.wideToLongParams.measureGroups[index].columns
							onChanged:	(selection) =>
							{
								var groups = dataSetWindow.wideToLongParams.measureGroups.slice()
								var group = Object.assign({}, groups[index])
								group.columns = selection
								groups[index] = group
								dataSetWindow.wideToLongParams.measureGroups = groups
							}
						}
					}

					JaspControls.MenuButton
					{
						height:				30 * preferencesModel.uiScale
						width:				height
						radius:				height
						iconSource:			jaspTheme.iconPath + "close-button.png"
						toolTip:			qsTr("Remove this measure group")
						onClicked:
						{
							var groups = dataSetWindow.wideToLongParams.measureGroups.slice()
							groups.splice(index, 1)
							dataSetWindow.wideToLongParams.measureGroups = groups
						}
					}
				}
			}

			JaspControls.RectangularButton
			{
				text:		qsTr("Add measure group")
				onClicked:
				{
					var groups = dataSetWindow.wideToLongParams.measureGroups.slice()
					groups.push({ columns: [] })
					dataSetWindow.wideToLongParams.measureGroups = groups
				}
			}

			RowLayout
			{
				Layout.fillWidth:	true

				Text
				{
					text:			qsTr("Levels column name")
					font:			jaspTheme.font
					color:			jaspTheme.textEnabled
				}

				TextField
				{
					Layout.fillWidth:	true
					font:				jaspTheme.font
					color:				jaspTheme.textEnabled
					text:				dataSetWindow.wideToLongParams.keyColumnName
					onEditingFinished:	dataSetWindow.wideToLongParams.keyColumnName = text
				}
			}

			Text
			{
				Layout.fillWidth:	true
				visible:			wideToLongPane.levelsWarning !== ""
				wrapMode:			Text.Wrap
				font:				jaspTheme.font
				color:				jaspTheme.controlWarningTextColor
				text:				wideToLongPane.levelsWarning
			}

			readonly property string levelsWarning: {
				var groups = dataSetWindow.wideToLongParams.measureGroups
				var withColumns = 0
				var reference = null
				for(var g = 0; g < groups.length; g++)
				{
					if(!groups[g].columns.length) continue
					withColumns++
					var meta = dataSetWindow.deriveGroupMeta(groups[g].columns)
					if(!reference) reference = meta.levels
					else if(meta.levels.join("\u0001") !== reference.join("\u0001"))
						return qsTr("The measure groups do not share the same levels: every group needs one column per measurement occasion, derived from a shared name prefix.")
				}
				return withColumns ? "" : qsTr("Pick the measure columns of at least one group.")
			}
		}

		// ---------- merge ----------
		ColumnLayout
		{
			id:					mergePane
			visible:			dataSetWindow.currentType === computedDataSetTypeMerge
			Layout.fillWidth:	true
			spacing:			6 * jaspTheme.uiScale

			Text
			{
				Layout.fillWidth:	true
				wrapMode:			Text.Wrap
				font:				jaspTheme.font
				color:				jaspTheme.textEnabled
				text:				qsTr("Combine the loaded datasets column-wise: every input contributes its key columns (matched positionally against the first input's keys) and its own columns.")
			}

			Repeater
			{
				model:	dataSetWindow.mergeParams.inputs.length

				ColumnLayout
				{
					required property int index

					property var mergeInput:	dataSetWindow.mergeParams.inputs[index]
					property var inputColumns:	mergeInput.filterId >= 0 ? dataSetWindow.workspace.dataSetColumnNamesByFilter(mergeInput.filterId) : []

					RowLayout
					{
						Layout.fillWidth:	true

						JaspControls.DropDown
						{
							Layout.fillWidth:	true
							label:				qsTr("Input %1").arg(index + 1)
							values:				dataSetWindow.workspace.dataSetFilterDropDownList()
							currentValue:		mergeInput.filterId >= 0 ? String(mergeInput.filterId) : ""
							onValueChanged:
							{
								var parsed = parseInt(currentValue)
								var inputs = dataSetWindow.mergeParams.inputs.slice()
								var input = Object.assign({}, inputs[index])
								input.filterId = isNaN(parsed) ? -1 : parsed
								input.keys = []
								input.columns = []
								inputs[index] = input
								dataSetWindow.mergeParams.inputs = inputs
							}
						}

						JaspControls.DropDown
						{
							visible:			index > 0
							label:				qsTr("Keep")
							values:				[ { label: qsTr("Only matching rows"),			value: "inner" },
												  { label: qsTr("All rows of the first dataset"), value: "left" },
												  { label: qsTr("All rows of this dataset"),	value: "right" },
												  { label: qsTr("All rows of both"),			value: "full" } ]
							currentValue:		mergeInput.joinType !== undefined ? mergeInput.joinType : "inner"
							onValueChanged:
							{
								var inputs = dataSetWindow.mergeParams.inputs.slice()
								var input = Object.assign({}, inputs[index])
								input.joinType = currentValue
								inputs[index] = input
								dataSetWindow.mergeParams.inputs = inputs
							}
						}

						JaspControls.MenuButton
						{
							height:				30 * preferencesModel.uiScale
							width:				height
							radius:				height
							iconSource:			jaspTheme.iconPath + "close-button.png"
							toolTip:			qsTr("Remove this input")
							onClicked:
							{
								var inputs = dataSetWindow.mergeParams.inputs.slice()
								inputs.splice(index, 1)
								dataSetWindow.mergeParams.inputs = inputs
							}
						}
					}

					RecipeColumnCheckList
					{
						listTitle:	index === 0 ? qsTr("Key columns (the shared identifiers)") : qsTr("Key columns (matched against input 1's keys)")
						options:	inputColumns
						selected:	mergeInput.keys
						onChanged:	(selection) =>
						{
							var inputs = dataSetWindow.mergeParams.inputs.slice()
							var input = Object.assign({}, inputs[index])
							input.keys = selection
							inputs[index] = input
							dataSetWindow.mergeParams.inputs = inputs
						}
					}

					RecipeColumnCheckList
					{
						listTitle:	qsTr("Columns to include")
						options:	inputColumns
						selected:	mergeInput.columns
						onChanged:	(selection) =>
						{
							var inputs = dataSetWindow.mergeParams.inputs.slice()
							var input = Object.assign({}, inputs[index])
							input.columns = selection
							inputs[index] = input
							dataSetWindow.mergeParams.inputs = inputs
						}
					}
				}
			}

			JaspControls.RectangularButton
			{
				text:		qsTr("Add input dataset")
				onClicked:
				{
					var inputs = dataSetWindow.mergeParams.inputs.slice()
					inputs.push({ filterId: -1, keys: [], columns: [], joinType: "inner" })
					dataSetWindow.mergeParams.inputs = inputs
				}
			}

			Text
			{
				Layout.fillWidth:	true
				visible:			mergePane.warning !== ""
				wrapMode:			Text.Wrap
				font:				jaspTheme.font
				color:				jaspTheme.controlWarningTextColor
				text:				mergePane.warning
			}

			readonly property string warning: {
				var inputs = dataSetWindow.mergeParams.inputs
				if(inputs.length < 2)	return qsTr("Add at least two input datasets.")
				var keyCount = -1
				for(var i = 0; i < inputs.length; i++)
				{
					if(inputs[i].filterId < 0)				return qsTr("Pick a dataset for every input.")
					if(!inputs[i].keys.length)				return qsTr("Pick the key columns of every input.")
					if(keyCount < 0)						keyCount = inputs[i].keys.length
					else if(inputs[i].keys.length !== keyCount) return qsTr("Every input needs the same number of key columns (matched positionally against the first input's).")
				}
				return ""
			}
		}

		// live validation of the qualified references in the R code as typed
		// (the scanner's first typed error). Non-blocking: it warns, the run itself still
		// fails loudly at the engine when a reference cannot resolve there.
		Text
		{
			id:					refWarning
			Layout.fillWidth:	true
			visible:			dataSetWindow.currentType === computedDataSetTypeRCode && refValidator.error !== ""
			wrapMode:			Text.Wrap
			font:				jaspTheme.fontCode
			color:				jaspTheme.controlWarningTextColor
			text:				qsTr("Note: ") + refValidator.error
		}

		// ---------- apply + error ----------
		RowLayout
		{
			Layout.fillWidth:	true
			visible:			dataSetWindow.isComputed

			JaspControls.RectangularButton
			{
				id:				insertColumnRefButton
				visible:		dataSetWindow.currentType === computedDataSetTypeRCode
				text:			qsTr("Insert reference")
				toolTip:		qsTr("Insert a column reference from another dataset or filter")
				onClicked:		refPicker.openForInsertion()
			}

			JaspControls.RectangularButton
			{
				id:				applyButton
				text:			qsTr("Apply dataset")
				Layout.alignment: Qt.AlignRight
				onClicked:		dataSetWindow.applyDataSet()
			}

			Text
			{
				Layout.fillWidth: true
				visible:		dataSetWindow.recipeError !== "" || (shownDataSet && shownDataSet.error.length > 0)
				text:			dataSetWindow.recipeError !== "" ? dataSetWindow.recipeError : (shownDataSet ? shownDataSet.error : "")
				color:			jaspTheme.red
				font:			jaspTheme.fontCode
				wrapMode:		Text.Wrap
			}
			}
		}
	}

	// outward-reference support for the dataset R code. The input-filter DropDown above is THE
	// fallback encoder selection for bare names in this editor (the "input filter" row): the
	// picker's context is that selected input filter's id - the same filter the run reads the
	// input slice through (EngineSync::computeDataSet -> engine resolves defaultInputFilterId)
	// - so its own-dataset columns come out of the picker as the bare names that resolve at
	// run time. This is a plain dataset rCode context (no compute filter of its own). The
	// validator is debounced and read-only: it warns, it never triggers a run.
	JaspControls.QualifiedColumnValidator
	{
		id:			refValidator
		workspace:	workspace
		target:		codeEdit
	}

	JaspControls.QualifiedColumnPicker
	{
		id:					refPicker
		target:				codeEdit
		workspace:			workspace
		contextFilterId:	shownDataSet && shownDataSet.defaultInputFilterId >= 0 ? shownDataSet.defaultInputFilterId : -1
	}
}
