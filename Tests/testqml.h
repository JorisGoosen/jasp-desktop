#ifndef TESTQML_H
#define TESTQML_H

#include <QtQuickTest>
#include <QObject>

class PreferencesModelBase;
class DataSetProvider;
class QQmlEngine;
class JaspTheme;

/// Minimal stand-in for MainWindow in the QML test engine (the harness never constructs
/// the real one, whose registration happens in its constructor): just the DataSetWindow
/// visibility flag, so DataSetWindow.qml's close() and any test toggling have something
/// to bind to.
class QmlTestMainWindowStub : public QObject
{
	Q_OBJECT
	Q_PROPERTY(bool dataSetWindowVisible READ dataSetWindowVisible WRITE setDataSetWindowVisible NOTIFY dataSetWindowVisibleChanged)

public:
	explicit QmlTestMainWindowStub(QObject * parent = nullptr) : QObject(parent) {}

	bool	dataSetWindowVisible()	const	{ return _dataSetWindowVisible; }
	void	setDataSetWindowVisible(bool dataSetWindowVisible)
	{
		if(dataSetWindowVisible == _dataSetWindowVisible) return;
		_dataSetWindowVisible = dataSetWindowVisible;
		emit dataSetWindowVisibleChanged();
	}

signals:
	void	dataSetWindowVisibleChanged();

private:
	bool	_dataSetWindowVisible	= false;
};

class TestQml : public QObject
{
	Q_OBJECT
public:
	explicit TestQml(QObject *parent = nullptr);

public slots:
	void applicationAvailable();

	void qmlEngineAvailable(QQmlEngine *engine);

	void cleanupTestCase();

private:
	QmlTestMainWindowStub	_qmlTestMainWindow;
};

#endif // TESTQML_H
