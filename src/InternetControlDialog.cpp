/*
 * InternetControlDialog.cpp - Teacher configuration dialog for allowed services
 *
 * Copyright (c) 2026 Veyon Community
 */

#include "InternetControlDialog.h"
#include "AllowedSitesCatalog.h"

#include <QCheckBox>
#include <QDialogButtonBox>
#include <QHBoxLayout>
#include <QLabel>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QSettings>
#include <QVBoxLayout>

namespace {

const QString s_settingsGroup = QStringLiteral("InternetControlPlugin");
const QString s_selectedServicesKey = QStringLiteral("SelectedServices");
const QString s_customUrlsKey = QStringLiteral("CustomUrls");
const QString s_legacyAllowedUrlsKey = QStringLiteral("AllowedUrls");
const QString s_senaiMigrationKey = QStringLiteral("SenaiPortalDefaultAdded");
const QString s_newServicesMigrationKey = QStringLiteral("FigmaAndSenaiIdentityDefaultsAdded");

QStringList allServiceIds()
{
	QStringList ids;
	for (const auto& service : allowedSiteServices())
	{
		ids.append(service.id);
	}
	return ids;
}

QStringList legacyDefaultUrls()
{
	return {
		QStringLiteral("wikipedia.org"),
		QStringLiteral("khanacademy.org"),
		QStringLiteral("moodle.org"),
		QStringLiteral("gov.br")
	};
}

QStringList normalizedLines(const QString& text)
{
	QStringList lines;
	for (const auto& line : text.split(QLatin1Char('\n'), Qt::SkipEmptyParts))
	{
		const auto trimmed = line.trimmed();
		if (!trimmed.isEmpty() && !lines.contains(trimmed, Qt::CaseInsensitive))
		{
			lines.append(trimmed);
		}
	}
	return lines;
}

QStringList customUrls(QSettings& settings)
{
	if (settings.contains(s_selectedServicesKey))
	{
		return settings.value(s_customUrlsKey).toStringList();
	}

	const auto legacyUrls = settings.value(s_legacyAllowedUrlsKey).toStringList();
	if (legacyUrls == legacyDefaultUrls())
	{
		return {};
	}
	return legacyUrls;
}

QStringList selectedServiceIds(QSettings& settings)
{
	QStringList ids;
	if (!settings.contains(s_selectedServicesKey))
	{
		ids = allServiceIds();
	}
	else
	{
		ids = settings.value(s_selectedServicesKey).toStringList();
	}
	if (!settings.value(s_senaiMigrationKey, false).toBool())
	{
		if (!ids.contains(QStringLiteral("senai")))
		{
			ids.append(QStringLiteral("senai"));
		}
		settings.setValue(s_selectedServicesKey, ids);
		settings.setValue(s_senaiMigrationKey, true);
		settings.sync();
	}
	if (!settings.value(s_newServicesMigrationKey, false).toBool())
	{
		for (const auto& serviceId : {QStringLiteral("figma"), QStringLiteral("identidadeSenai")})
		{
			if (!ids.contains(serviceId))
			{
				ids.append(serviceId);
			}
		}
		settings.setValue(s_selectedServicesKey, ids);
		settings.setValue(s_newServicesMigrationKey, true);
		settings.sync();
	}
	return ids;
}

} // namespace

InternetControlDialog::InternetControlDialog(QWidget* parent) :
	QDialog(parent),
	m_allowedUrlsEdit(nullptr)
{
	setWindowTitle(tr("Configurar Sites Permitidos - Veyon"));
	resize(560, 600);
	setupUi();
}

void InternetControlDialog::setupUi()
{
	auto* mainLayout = new QVBoxLayout(this);

	auto* headerLabel = new QLabel(
		tr("<h3>Serviços liberados para os alunos</h3>"
		   "<p>O padrão permite os serviços escolares marcados abaixo. O professor pode liberar todos os sites ou bloquear tudo pelos comandos do Veyon.</p>"
		   "<p>Marque os serviços que a turma poderá usar e acrescente endereços próprios, um por linha.</p>"),
		this);
	headerLabel->setWordWrap(true);
	mainLayout->addWidget(headerLabel);

	QSettings settings;
	settings.beginGroup(s_settingsGroup);
	const auto selectedIds = selectedServiceIds(settings);
	for (const auto& service : allowedSiteServices())
	{
		auto* checkBox = new QCheckBox(service.name, this);
		checkBox->setProperty("serviceId", service.id);
		checkBox->setChecked(selectedIds.contains(service.id));
		mainLayout->addWidget(checkBox);
		m_serviceChecks.append(checkBox);
	}

	mainLayout->addWidget(new QLabel(tr("<b>Sites adicionais</b>"), this));
	m_allowedUrlsEdit = new QPlainTextEdit(this);
	m_allowedUrlsEdit->setPlaceholderText(
		tr("Um endereço por linha, por exemplo:\nwikipedia.org\nhttps://portal.minhaescola.edu.br/"));
	m_allowedUrlsEdit->setPlainText(customUrls(settings).join(QLatin1Char('\n')));
	settings.endGroup();
	mainLayout->addWidget(m_allowedUrlsEdit, 1);

	auto* presetLayout = new QHBoxLayout();
	auto* clearBtn = new QPushButton(tr("Limpar sites adicionais"), this);
	connect(clearBtn, &QPushButton::clicked, m_allowedUrlsEdit, &QPlainTextEdit::clear);
	presetLayout->addWidget(clearBtn);

	auto* defaultsBtn = new QPushButton(tr("Restaurar padrão escolar"), this);
	connect(defaultsBtn, &QPushButton::clicked, this, &InternetControlDialog::onRestoreDefaultsClicked);
	presetLayout->addWidget(defaultsBtn);
	mainLayout->addLayout(presetLayout);

	auto* buttonBox = new QDialogButtonBox(QDialogButtonBox::Ok | QDialogButtonBox::Cancel, this);
	connect(buttonBox, &QDialogButtonBox::accepted, this, &InternetControlDialog::onSaveClicked);
	connect(buttonBox, &QDialogButtonBox::rejected, this, &QDialog::reject);
	mainLayout->addWidget(buttonBox);
}

QStringList InternetControlDialog::allowedUrls() const
{
	QStringList urls;
	for (const auto* checkBox : m_serviceChecks)
	{
		if (!checkBox->isChecked())
		{
			continue;
		}

		const auto serviceId = checkBox->property("serviceId").toString();
		for (const auto& service : allowedSiteServices())
		{
			if (service.id == serviceId)
			{
				for (const auto& url : service.urls)
				{
					if (!urls.contains(url))
					{
						urls.append(url);
					}
				}
				break;
			}
		}
	}

	for (const auto& url : normalizedLines(m_allowedUrlsEdit->toPlainText()))
	{
		if (!urls.contains(url, Qt::CaseInsensitive))
		{
			urls.append(url);
		}
	}
	return urls;
}

void InternetControlDialog::onSaveClicked()
{
	QStringList selectedIds;
	for (const auto* checkBox : m_serviceChecks)
	{
		if (checkBox->isChecked())
		{
			selectedIds.append(checkBox->property("serviceId").toString());
		}
	}
	saveConfiguration(selectedIds, normalizedLines(m_allowedUrlsEdit->toPlainText()));
	accept();
}

void InternetControlDialog::onRestoreDefaultsClicked()
{
	for (auto* checkBox : m_serviceChecks)
	{
		checkBox->setChecked(true);
	}
	m_allowedUrlsEdit->clear();
}

QStringList InternetControlDialog::loadAllowedUrls()
{
	QSettings settings;
	settings.beginGroup(s_settingsGroup);
	const auto selectedIds = selectedServiceIds(settings);
	auto urls = customUrls(settings);
	settings.endGroup();

	for (const auto& service : allowedSiteServices())
	{
		if (!selectedIds.contains(service.id))
		{
			continue;
		}
		for (const auto& url : service.urls)
		{
			if (!urls.contains(url, Qt::CaseInsensitive))
			{
				urls.append(url);
			}
		}
	}
	return urls;
}

QStringList InternetControlDialog::defaultAllowedUrls()
{
	return defaultAllowedSiteUrls();
}

void InternetControlDialog::saveConfiguration(const QStringList& serviceIds, const QStringList& customUrls)
{
	QSettings settings;
	settings.beginGroup(s_settingsGroup);
	settings.setValue(s_selectedServicesKey, serviceIds);
	settings.setValue(s_customUrlsKey, normalizedLines(customUrls.join(QLatin1Char('\n'))));
	settings.remove(s_legacyAllowedUrlsKey);
	settings.endGroup();
	settings.sync();
}
