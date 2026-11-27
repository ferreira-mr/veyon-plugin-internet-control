/*
 * InternetControlDialog.h - Teacher configuration dialog for Web Filtering
 *
 * Copyright (c) 2026 Veyon Community
 */

#pragma once

#include <QDialog>
#include <QStringList>
#include <QVector>

class QCheckBox;
class QPlainTextEdit;

class InternetControlDialog : public QDialog
{
	Q_OBJECT
public:
	explicit InternetControlDialog(QWidget* parent = nullptr);

	QStringList allowedUrls() const;

	static QStringList loadAllowedUrls();
	static QStringList defaultAllowedUrls();
	static void saveConfiguration(const QStringList& serviceIds, const QStringList& customUrls);

private Q_SLOTS:
	void onSaveClicked();
	void onRestoreDefaultsClicked();

private:
	void setupUi();

	QPlainTextEdit* m_allowedUrlsEdit;
	QVector<QCheckBox*> m_serviceChecks;
};
