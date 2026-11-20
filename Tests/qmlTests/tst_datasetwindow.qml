import QtQuick
import QtTest
import JASP
// The Widgets components live in the app's qrc (JASPDesktopLib), not in an importable
// module for this harness - import the qrc directory directly.
import "qrc:/components/JASP/Widgets"

// Smoke test for DataSetWindow (the dataset constructor / R code window at the top of
// the data panel). The harness has no MainWindow and no DataSetPackage (see testqml.cpp),
// so the window runs here in its "no dataset" state - which still instantiates every
// binding and pane, and proves close() routes through MainWindow::dataSetWindowVisible.
TestCase
{
	name:		"TestDataSetWindow"
	width:		900
	height:		600
	when:		windowShown

	DataSetWindow
	{
		id:		win
		width:	900
		height:	600
	}

	function test_instantiates_in_no_dataset_state()
	{
		// No dataset -> nothing computed: both editor panes are hidden. The type dropdown
		// is value-based (it binds {label, value} options) and hands values back as
		// strings; with no dataset its value is "-1" (harmless - the valueChanged handler
		// guards on shownDataSet). NB: tests run alphabetically, so the description field
		// may still hold test_description_writes_back's text here - not asserted.
		verify(!win.dataSetConstructor.visible)
		verify(!win.codeEditRectangle.visible)
		verify(win.dataSetTypeDropDown.currentValue === "-1")
	}

	function test_close_toggles_mainWindow_flag()
	{
		mainWindow.dataSetWindowVisible = true
		win.close()
		compare(mainWindow.dataSetWindowVisible, false)
	}

	function test_description_writes_back()
	{
		// Without a dataset the description edit is a no-op (guarded), but the field
		// itself must be editable without throwing.
		win.descriptionField.text = "some description"
		compare(win.descriptionField.text, "some description")
	}
}
