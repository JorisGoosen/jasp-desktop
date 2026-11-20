import QtQuick.Controls
import QtQuick.Layouts
import QtQuick
import JASP.Controls	as JaspControls


Rectangle
{
	id:				rootDataset
	color:			jaspTheme.uiBackground

	property int leftHandSpace: 0 //Used to allow splithandler to move out of the screen on the left a bit.

	// FilterWindow, VariablesWindow and DataSetWindow are mutually exclusive: opening one
	// closes the others through their usual close route. The confirm dialogs are modal
	// (blocking), so the outcome is known as soon as requestClose() returns: if closing one
	// was cancelled we also abort the open of the window we just triggered, so they are never
	// both visible. DataSetWindow closes plainly (it is apply-driven, nothing to save), so
	// opening Filter/Variables only closes it - it can never cancel them.
	Connections
	{
		target: filterModel
		function onFilterVisibleChanged()
		{
			if(!filterModel.filterVisible)
				return
			mainWindow.dataSetWindowVisible = false	// plain close, cannot be cancelled
			if(columnModel.visible && variablesWindow && !variablesWindow.requestClose())
				filterModel.filterVisible = false	// the user cancelled, so abort opening the FilterWindow
		}
	}

	Connections
	{
		target: columnModel
		function onVisibleChanged()
		{
			if(!columnModel.visible)
				return
			mainWindow.dataSetWindowVisible = false	// plain close, cannot be cancelled
			if(filterModel.filterVisible && filterLoader.item)
			{
				filterLoader.item.requestClose()
				if(filterModel.filterVisible)			// still open => the user cancelled
					columnModel.visible = false			// so abort opening the VariablesWindow
			}
		}
	}

	Connections
	{
		target: mainWindow
		function onDataSetWindowVisibleChanged()
		{
			if(!mainWindow.dataSetWindowVisible)
				return
			// DataSetWindow itself closes plainly; only a cancelled close of one of the
			// other two can abort opening it.
			if(columnModel.visible && variablesWindow && !variablesWindow.requestClose())
			{
				mainWindow.dataSetWindowVisible = false	// the user cancelled, so abort opening the DataSetWindow
				return
			}
			if(filterModel.filterVisible && filterLoader.item)
			{
				filterLoader.item.requestClose()
				if(filterModel.filterVisible)			// still open => the user cancelled
					mainWindow.dataSetWindowVisible = false
			}
		}
	}

	//The always-visible tab bar: every dataset appears as a header tab (it opens/closes the
	//DataSetWindow and switches the shown dataset) with its filters as tabs next to it (they
	//open/close the FilterWindow). The windows themselves show underneath, in the SplitView.
	Rectangle
	{
		id:					tabsBackground
		anchors
		{
			top:			parent.top
			left:			parent.left
			right:			parent.right
			leftMargin:		rootDataset.leftHandSpace
		}
		color:				jaspTheme.uiBackground
		border.width:		1
		border.color:		jaspTheme.buttonBorderColor
		height:				tabsFlickable.height + jaspTheme.generalAnchorMargin + 1 //+1 for line on the bottom
		z:					1
		clip:				true

		Flickable
		{
			id:				tabsFlickable
			anchors
			{
				top:			tabsBackground.top
				left:			tabsBackground.left
				right:			tabsBackground.right
				margins:		jaspTheme.generalAnchorMargin
			}
			implicitHeight:	tabsRow.height
			height:			tabsRow.height
			contentHeight:	tabsRow.height
			contentWidth:	tabsRow.width

			RowLayout
			{
				id:		tabsRow
				z:		2
				width:	Math.max(implicitWidth, tabsFlickable.width)

				Repeater
				{
					model:	filterModel.filterDropDownList

					FilterWindowTabButton
					{
						property string labelText:			modelData["label"]
						property string valueText:			modelData["value"]
						property string entryDataSetName:	modelData["dataSetName"] !== undefined ? modelData["dataSetName"] : ""

						isDataSetHeader:	valueText == "-" || valueText == "*"
						dataSetName:		entryDataSetName
						text:				doSeparator ? "" : labelText

						buttonActive:		isDataSetHeader ? valueText == "*" : filterModel.currentFilterId == valueText
						showTextField:		isDataSetHeader ? buttonActive : (buttonActive && filterModel.currentFilter != "DEFAULT_FILTER")
						doSeparator:		valueText == "---"

						onClicked:
						{
							if(doSeparator)
								return	//the "+"-button inside the separator entry adds a filter

							if(isDataSetHeader)
							{
								//The dataset tab opens/closes the DataSetWindow; an inactive
								//dataset's tab also switches to it first.
								if(buttonActive)
									mainWindow.dataSetWindowVisible = !mainWindow.dataSetWindowVisible
								else
								{
									dataSetPackage.workspace.setShownDataSet(dataSetName)
									mainWindow.dataSetWindowVisible = true
								}
								return
							}

							//A filter tab switches to that filter and opens the window; the
							//active tab closes it again. Unapplied constructor edits get the
							//usual save/discard/cancel route (which can cancel the switch).
							var switchOrClose = function()
							{
								if(buttonActive)
									filterModel.filterVisible = false
								else
								{
									filterModel.currentFilterId = valueText
									filterModel.filterVisible = true
								}
							}

							if(filterLoader.item)
								filterLoader.item.askIfChanged(switchOrClose)
							else
								switchOrClose()
						}
					}
				}

				JaspControls.MenuButton
				{
					id:						addDataSetButtonTop
					iconSource:				jaspTheme.iconPath + "/round_addition.png"
					onClicked:				mainWindow.addNewDataSet()
					radius:					height
					toolTip:				qsTr("New dataset")
				}

				Item
				{
					Layout.fillWidth: true
				}
			}
		}
	}

    SplitView
    {
		id:					splitViewData
		anchors
		{
			top:			tabsBackground.bottom
			left:			parent.left
			right:			parent.right
			bottom:			parent.bottom
			leftMargin:		rootDataset.leftHandSpace
		}
		orientation:		Qt.Vertical
		
		Loader
		{
			id:							filterLoader
			SplitView.minimumHeight:	preferencesModel.uiScale * 200
			SplitView.preferredHeight:	Screen.desktopAvailableHeight / 3
			SplitView.maximumHeight:	splitViewData.height
			
			sourceComponent:			filterComponent
			active:						filterModel.filterVisible
			visible:					filterModel.filterVisible
		}
		
		Component
		{
			id:	filterComponent
			
			FilterWindow
			{
				id:							filterWindow
				objectName:					"filterWindow"
	
			}
		}

		Loader
		{
			id:							dataSetLoader
			SplitView.minimumHeight:	preferencesModel.uiScale * 200
			SplitView.preferredHeight:	Screen.desktopAvailableHeight / 3
			SplitView.maximumHeight:	splitViewData.height
			
			sourceComponent:			dataSetComponent
			active:						mainWindow.dataSetWindowVisible
			visible:					mainWindow.dataSetWindowVisible
		}
		
		Component
		{
			id:	dataSetComponent
			
			DataSetWindow
			{
				id:							dataSetWindow
				objectName:					"dataSetWindow"
			}
		}

		VariablesWindow
		{
			id:							variablesWindow
			SplitView.minimumHeight:	calculatedMinimumHeight
			SplitView.preferredHeight:	calculatedPreferredHeight
			SplitView.maximumHeight:	splitViewData.height
		}

		DataTableView
		{
			objectName:					"dataSetTableView"
			SplitView.fillHeight:		true
			onDoubleClicked:			ribbonModel.showData()
			isMainDataViewer:			true
			SplitView.minimumHeight:	calculatedMinimumHeight
        }

		handle: Rectangle
		{
			implicitHeight:	jaspTheme.splitHandleWidth * 0.8;
			color:			SplitHandle.hovered || SplitHandle.pressed ? jaspTheme.grayLighter : jaspTheme.uiBackground

			Item
			{
				id:							threeDots
				width:						height * 4
				height:						jaspTheme.splitHandleWidth * 0.3
				anchors.centerIn:			parent
				property color	kleur:		jaspTheme.grayDarker

				Rectangle
				{
					color:		threeDots.kleur
					width:		height
					radius:		width

					anchors
					{
						top:	parent.top
						left:	parent.left
						bottom:	parent.bottom
					}
				}

				Rectangle
				{
					color:		threeDots.kleur
					width:		height
					radius:		width
					anchors
					{
						top:				parent.top
						bottom:				parent.bottom
						horizontalCenter:	parent.horizontalCenter
					}
				}

				Rectangle
				{
					color:		threeDots.kleur
					width:		height
					radius:		width

					anchors
					{
						top:	parent.top
						right:	parent.right
						bottom:	parent.bottom
					}
				}
			}
		}
	}
}
