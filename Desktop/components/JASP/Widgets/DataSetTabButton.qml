import QtQuick
import QtQuick.Controls
import JASP.Controls	as JaspControls
import JASP
import QtQuick.Layouts

Item
{
	id:					root
	implicitHeight:		theButton.implicitHeight
	implicitWidth:		theButton.width + (dataSetComputing ? spinnerSpace : 0)
	height:				implicitHeight
	width:				implicitWidth
	
	property alias	text:			theButton.text
	property alias	iconSource:		theButton.iconSource
	property string	dataSetName:	""
	property string	description:	""
	property bool	buttonActive:	dataSetPackage && dataSetPackage.workspace && dataSetPackage.workspace.shownDataSet && dataSetName === dataSetPackage.workspace.shownDataSet.name
	property bool	showTextField:	buttonActive
	property alias	theButton:		theButton
	property bool   isComputed:		false;

	//The tab's own dataset (not just the shown one), for the computing spinner below.
	property var	dataSetObject:	dataSetPackage && dataSetPackage.workspace ? dataSetPackage.workspace.dataSetByNameQ(dataSetName) : null
	//A computed dataset that is currently invalidated sits between invalidation and its next
	//successful run: show the same spinner the computed-column headers show.
	property bool	dataSetComputing:	isComputed && dataSetObject && dataSetObject.invalidated
	property real	spinnerSpace:	20 * jaspTheme.uiScale

	signal clicked();
	signal doubleClicked();

	LoadingIndicator
	{
		id:						dataSetComputingIndicator
		width:					16 * jaspTheme.uiScale
		height:					width
		visible:				root.dataSetComputing
		anchors.verticalCenter:	theButton.verticalCenter
		x:						(root.spinnerSpace - width) / 2
	}

	Loader
	{
		id:					textFieldLoader
		sourceComponent:	showTextField ? textField : undefined
		anchors.centerIn:	theButton
		z:					10
		
	}
	
	JaspControls.RoundedButton
	{
		id:			theButton
		height:		implicitHeight + offset
		width:		showTextField ? Math.max(implicitWidth, textFieldLoader.width + jaspTheme.generalAnchorMargin) : implicitWidth
		
		property real offset: 4 * jaspTheme.uiScale
		
		y:		-1 * offset + 1
		
		onClicked:			parent.clicked()
		onDoubleClicked:	parent.doubleClicked()
		color:				buttonActive ? jaspTheme.white : jaspTheme.buttonColor
		//The active tab is clickable too: it toggles the DataSetWindow (see DataTableView's
		//onClicked). The rename TextInput/delete button sit on top of it (z:10) and consume
		//their own clicks.
		textColor:			!showTextField ? jaspTheme.textEnabled : theButton.color;
		
		Rectangle
		{
			id:				disabledTabButtonLineBottom
			color:			parent.border.color
			height:			1
			visible:		!buttonActive
			anchors
			{
				left:			parent.left
				right:			parent.right
				bottom:			parent.bottom
				bottomMargin:	parent.implicitHeight
			}
		}
		
		toolTip:		description
	}
	
	Component
	{
		id:	textField
		
		RowLayout
		{
			TextInput
			{
				id:		textInput
				font:	jaspTheme.font
				color:	jaspTheme.textEnabled
				text:	theButton.text
				
				onEditingFinished:	dataSetPackage.workspace.shownDataSet.title = text
			}
			
			JaspControls.MenuButton
			{
				id:					deleteButton
				height:				textInput.height
				width:				height
				radius:				height
				iconSource:			jaspTheme.iconPath + "close-button.png"
				onClicked:
				{
					if (messages.showYesNoQML(
						qsTr("Delete dataset"),
						qsTr("Are you sure you want to delete the dataset '%1'? This cannot be undone.").arg(root.dataSetName),
						qsTr("Delete"),
						qsTr("Cancel")))
						dataSetPackage.workspace.deleteShownDataSet()
				}
				toolTip:			qsTr("Delete dataset")
			}
			
			
		}
	}
}
