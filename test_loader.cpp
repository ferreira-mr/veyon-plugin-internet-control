#include <QCoreApplication>
#include <QPluginLoader>
#include <QJsonObject>
#include <QJsonDocument>
#include <cstdio>
#include <cstring>
#include "PluginInterface.h"
#include "FeatureProviderInterface.h"
#include "veyonconfig.h"

#include <windows.h>

int main(int argc, char** argv) {
    SetDllDirectoryW(L"C:\\Program Files\\Veyon");
    QCoreApplication app(argc, argv);
    QPluginLoader loader("C:/Projetos/plugin-veyon/build/internetcontrol.dll");
    
    QByteArray meta = QJsonDocument(loader.metaData()).toJson();
    fprintf(stderr, "Metadata: %s\n", meta.constData());
    
    QObject* obj = loader.instance();
    fprintf(stderr, "Instance pointer: %p\n", (void*)obj);
    if (!obj) {
        fprintf(stderr, "Error string: %s\n", loader.errorString().toUtf8().constData());
        return 1;
    }

    auto iface = qobject_cast<PluginInterface*>(obj);
    fprintf(stderr, "PluginInterface pointer: %p\n", (void*)iface);
    if (!iface || iface->name() != QStringLiteral("InternetControl")) {
        fprintf(stderr, "ERROR: InternetControl plugin interface unavailable\n");
        return 2;
    }
    fprintf(stderr, "Plugin name: %s\n", iface->name().toUtf8().constData());
    const auto pluginModule = GetModuleHandleW(L"C:\\Projetos\\plugin-veyon\\build\\internetcontrol.dll");
    const auto getBuildVersion = pluginModule
        ? reinterpret_cast<const char* (*)()>(GetProcAddress(pluginModule, "veyonPluginBuildVersion"))
        : nullptr;
    if (!getBuildVersion || std::strcmp(getBuildVersion(), VEYON_VERSION) != 0) {
        fprintf(stderr, "ERROR: Plugin build version is missing or does not match Veyon %s\n", VEYON_VERSION);
        return 5;
    }
    fprintf(stderr, "Plugin build version: %s\n", getBuildVersion());
    auto featureProvider = qobject_cast<FeatureProviderInterface*>(obj);
    if (!featureProvider) {
        fprintf(stderr, "ERROR: FeatureProviderInterface unavailable\n");
        return 3;
    }
    bool hasMute = false;
    bool hasRelease = false;
    for (const auto& feature : featureProvider->featureList()) {
        const auto featureName = feature.name();
        fprintf(stderr, "Feature: %s\n", featureName.toUtf8().constData());
        hasMute = hasMute || featureName == QStringLiteral("ClassroomMuteSound");
        hasRelease = hasRelease || featureName == QStringLiteral("ClassroomReleaseSound");
    }
    if (!hasMute || !hasRelease) {
        fprintf(stderr, "ERROR: classroom audio features missing\n");
        return 4;
    }
    fprintf(stderr, "Classroom audio features: available\n");
    return 0;
}
