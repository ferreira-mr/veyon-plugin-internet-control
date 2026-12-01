/*
 * AllowedSitesCatalog.h - Default classroom allowlist services
 *
 * Copyright (c) 2026 Veyon Community
 */

#pragma once

#include <QString>
#include <QStringList>
#include <QVector>

struct AllowedSiteService
{
	QString id;
	QString name;
	QStringList urls;
};

inline const QVector<AllowedSiteService>& allowedSiteServices()
{
	static const QVector<AllowedSiteService> services = {
		{
			QStringLiteral("senai"), QStringLiteral("Portal SENAI-SP"),
			{
				QStringLiteral("https://sp.senai.br/*"),
				QStringLiteral("https://www.sp.senai.br/*"),
				QStringLiteral("*.sp.senai.br")
			}
		},
		{
			QStringLiteral("gemini"), QStringLiteral("Gemini"),
			{
				QStringLiteral("gemini.google.com"),
				QStringLiteral("accounts.google.com"),
				QStringLiteral("ogs.google.com"),
				QStringLiteral("ssl.gstatic.com"),
				QStringLiteral("fonts.googleapis.com"),
				QStringLiteral("apis.google.com"),
				QStringLiteral("jnn-pa.googleapis.com"),
				QStringLiteral("waa-pa.clients6.google.com"),
				QStringLiteral("lh5.googleusercontent.com"),
				QStringLiteral("lh3.googleusercontent.com"),
				QStringLiteral("csp.withgoogle.com"),
				QStringLiteral("fonts.gstatic.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.gstatic.com"),
				QStringLiteral("*.googleusercontent.com")
			}
		},
		{
			QStringLiteral("classroom"), QStringLiteral("Google Classroom"),
			{
				QStringLiteral("classroom.google.com"),
				QStringLiteral("classroom.googleapis.com"),
				QStringLiteral("clients6.google.com"),
				QStringLiteral("accounts.google.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.gstatic.com"),
				QStringLiteral("*.googleusercontent.com")
			}
		},
		{
			QStringLiteral("drive"), QStringLiteral("Google Drive"),
			{
				QStringLiteral("drive.google.com"),
				QStringLiteral("*.drive.google.com"),
				QStringLiteral("googledrive.com"),
				QStringLiteral("drive.usercontent.google.com"),
				QStringLiteral("drive-data-export.usercontent.google.com"),
				QStringLiteral("drive-data-export-eu.usercontent.google.com"),
				QStringLiteral("gg.google.com"),
				QStringLiteral("apis.google.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.googleusercontent.com"),
				QStringLiteral("*.gstatic.com"),
				QStringLiteral("*.gvt1.com"),
				QStringLiteral("*.clients0.google.com"),
				QStringLiteral("*.clients1.google.com"),
				QStringLiteral("*.clients2.google.com"),
				QStringLiteral("*.clients3.google.com"),
				QStringLiteral("*.clients4.google.com"),
				QStringLiteral("*.clients5.google.com"),
				QStringLiteral("*.clients6.google.com"),
				QStringLiteral("*.clients7.google.com"),
				QStringLiteral("*.clients8.google.com"),
				QStringLiteral("*.clients9.google.com"),
				QStringLiteral("clients0.google.com"),
				QStringLiteral("clients1.google.com"),
				QStringLiteral("clients2.google.com"),
				QStringLiteral("clients3.google.com"),
				QStringLiteral("clients4.google.com"),
				QStringLiteral("clients5.google.com"),
				QStringLiteral("clients6.google.com"),
				QStringLiteral("clients7.google.com"),
				QStringLiteral("clients8.google.com"),
				QStringLiteral("clients9.google.com")
			}
		},
		{
			QStringLiteral("docs"), QStringLiteral("Google Docs"),
			{
				QStringLiteral("https://docs.google.com/document/*"),
				QStringLiteral("*.docs.google.com"),
				QStringLiteral("*.c.docs.google.com"),
				QStringLiteral("accounts.google.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.googleusercontent.com"),
				QStringLiteral("*.gstatic.com")
			}
		},
		{
			QStringLiteral("sheets"), QStringLiteral("Planilhas Google"),
			{
				QStringLiteral("https://docs.google.com/spreadsheets/*"),
				QStringLiteral("sheets.google.com"),
				QStringLiteral("*.docs.google.com"),
				QStringLiteral("*.c.docs.google.com"),
				QStringLiteral("accounts.google.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.googleusercontent.com"),
				QStringLiteral("*.gstatic.com")
			}
		},
		{
			QStringLiteral("slides"), QStringLiteral("Apresentações Google"),
			{
				QStringLiteral("https://docs.google.com/presentation/*"),
				QStringLiteral("slides.google.com"),
				QStringLiteral("*.docs.google.com"),
				QStringLiteral("*.c.docs.google.com"),
				QStringLiteral("accounts.google.com"),
				QStringLiteral("*.googleapis.com"),
				QStringLiteral("*.googleusercontent.com"),
				QStringLiteral("*.gstatic.com")
			}
		},
		{
			QStringLiteral("canva"), QStringLiteral("Canva"),
			{
				QStringLiteral("*.canva.com"),
				QStringLiteral("*.canvacode.com"),
				QStringLiteral("*.canva-apps.com"),
				QStringLiteral("challenges.cloudflare.com"),
				QStringLiteral("*.canva.link"),
				QStringLiteral("*.canva.ai")
			}
		},
		{
			QStringLiteral("figma"), QStringLiteral("Figma"),
			{
				QStringLiteral("figma.com"),
				QStringLiteral("*.figma.com"),
				QStringLiteral("*.figma.site"),
				QStringLiteral("*.makeproxy-c.figma.site"),
				QStringLiteral("*.makeproxy-m.figma.site"),
				QStringLiteral("*.awswaf.com"),
				QStringLiteral("*.esm.sh"),
				QStringLiteral("*.jsdelivr.net"),
				QStringLiteral("*.figma.app"),
				QStringLiteral("*.arkoselabs.com"),
				QStringLiteral("*.weavy.ai"),
				QStringLiteral("*.figmaweave.com"),
				QStringLiteral("*.prodregistryv2.org")
			}
		},
		{
			QStringLiteral("identidadeSenai"), QStringLiteral("Identidade SENAI"),
			{
				QStringLiteral("https://identidade.senai.br/*"),
				QStringLiteral("*.identidade.senai.br")
			}
		},
		{
			QStringLiteral("transitRoom"), QStringLiteral("Transit Room"),
			{
				QStringLiteral("https://niloweb.com.br/transit-room/*"),
				QStringLiteral("https://cdn.jsdelivr.net/npm/bootstrap"),
				QStringLiteral("https://cdn.jsdelivr.net/npm/bootstrap-icons"),
				QStringLiteral("https://cdn.jsdelivr.net/npm/sweetalert2"),
				QStringLiteral("https://code.jquery.com/jquery-3.7.1.min.js"),
				QStringLiteral("https://cdnjs.cloudflare.com/ajax/libs/animate.css/4.1.1/*")
			}
		}
	};
	return services;
}

inline QStringList defaultAllowedSiteUrls()
{
	QStringList urls;
	for (const auto& service : allowedSiteServices())
	{
		for (const auto& url : service.urls)
		{
			if (!urls.contains(url))
			{
				urls.append(url);
			}
		}
	}
	return urls;
}
