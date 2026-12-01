#include "veyonconfig.h"

#if defined(_WIN32)
#define VEYON_PLUGIN_BUILD_VERSION_EXPORT __declspec(dllexport)
#else
#define VEYON_PLUGIN_BUILD_VERSION_EXPORT __attribute__((visibility("default")))
#endif

extern "C" VEYON_PLUGIN_BUILD_VERSION_EXPORT const char* veyonPluginBuildVersion()
{
	return VEYON_VERSION;
}
