/*
 * InternetControlPlugin.h - Declaration of InternetControlPlugin class
 *
 * Copyright (c) 2026 Veyon Community
 */

#pragma once

#include "FeatureProviderInterface.h"
#include "PluginInterface.h"

#include <atomic>
#include <functional>
#include <QStringList>
#include <QPointer>
#include <QSet>

class QTimer;
class VeyonMasterInterface;

class InternetControlPlugin : public QObject, public FeatureProviderInterface, public PluginInterface
{
	Q_OBJECT
	Q_PLUGIN_METADATA(IID "io.veyon.Veyon.Plugins.InternetControl")
	Q_INTERFACES(PluginInterface FeatureProviderInterface)

public:
	enum class Command
	{
		StartBlock,
		StopBlock,
		SetMode,
		UpdateAllowedUrls,
		SetSoundMuted
	};
	Q_ENUM(Command)

	enum class InternetMode
	{
		AllowedSites,
		AllowAll,
		BlockAll
	};
	Q_ENUM(InternetMode)

	enum class Argument
	{
		AllowedUrls,
		Mode,
		SoundMuted
	};
	Q_ENUM(Argument)

	explicit InternetControlPlugin(QObject* parent = nullptr);
	~InternetControlPlugin() override = default;

	Plugin::Uid uid() const override
	{
		return Plugin::Uid{ QStringLiteral("1f9c3d4a-5b6c-7e8f-9a0b-1c2d3e4f5a6b") };
	}

	QVersionNumber version() const override
	{
		return QVersionNumber(1, 3);
	}

	QString name() const override
	{
		return QStringLiteral("InternetControl");
	}

	QString description() const override
	{
		return tr("Controle e Bloqueio de Internet para Alunos");
	}

	QString vendor() const override
	{
		return QStringLiteral("Veyon Community");
	}

	QString copyright() const override
	{
		return QStringLiteral("Copyright (c) 2026");
	}

	const FeatureList& featureList() const override
	{
		return m_features;
	}

	bool controlFeature(Feature::Uid featureUid, Operation operation, const QVariantMap& arguments,
						const ComputerControlInterfaceList& computerControlInterfaces) override;

	bool startFeature(VeyonMasterInterface& master, const Feature& feature,
					  const ComputerControlInterfaceList& computerControlInterfaces) override;

	bool stopFeature(VeyonMasterInterface& master, const Feature& feature,
					 const ComputerControlInterfaceList& computerControlInterfaces) override;

	bool handleFeatureMessage(VeyonServerInterface& server, const MessageContext& messageContext,
							  const FeatureMessage& message) override;

	bool handleFeatureMessage(VeyonWorkerInterface& worker, const FeatureMessage& message) override;

	bool isFeatureActive(VeyonServerInterface& server, Feature::Uid featureUid) const override;

private:
	void applyStart(const QStringList& allowedUrls);
	void applyStop();
	void applyMode(InternetMode mode, const QStringList& allowedUrls);
	void initializeServerMode();
	void checkInteractiveSession();
	void updateAllowedUrls(const QStringList& allowedUrls);
	void applySoundMuted(bool muted);
	void trackMaster(VeyonMasterInterface& master);
	void syncConnectedComputers();
	static void runSerialized(const std::function<void()>& task);
	static void persistState(InternetMode mode, const QString& sessionId, const QStringList& allowedUrls);
	static bool isStudentMachine();
	static QString currentSessionIdentity();

	InternetMode m_mode{InternetMode::AllowedSites};
	QStringList m_allowedUrls;
	QString m_sessionIdentity;
	QTimer* m_sessionTimer{nullptr};
	QTimer* m_soundEnforcementTimer{nullptr};
	QTimer* m_masterSyncTimer{nullptr};
	QPointer<VeyonMasterInterface> m_master;
	QSet<QString> m_syncedComputers;
	QStringList m_masterAllowedUrls;
	std::atomic_bool m_soundMuted{true};
	std::atomic_bool m_soundTaskPending{false};
	bool m_hasInteractiveSession{false};

	const Feature m_blockTotalFeature;
	const Feature m_blockWhitelistFeature;
	const Feature m_allowAllFeature;
	const Feature m_muteSoundFeature;
	const Feature m_releaseSoundFeature;
	const Feature m_configureFeature;
	const FeatureList m_features;
};
