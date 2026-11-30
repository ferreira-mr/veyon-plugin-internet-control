/*
 * WindowsAudioManager.cpp - Controls active Windows audio output endpoints.
 */

#include "WindowsAudioManager.h"

#include "InternetControlLog.h"

#include <windows.h>
#include <mmdeviceapi.h>
#include <endpointvolume.h>

namespace
{
const CLSID s_mmDeviceEnumeratorClass =
	{ 0xbcde0395, 0xe52f, 0x467c, { 0x8e, 0x3d, 0xc4, 0x57, 0x92, 0x91, 0x69, 0x2e } };
const IID s_mmDeviceEnumeratorInterface =
	{ 0xa95664d2, 0x9614, 0x4f35, { 0xa7, 0x46, 0xde, 0x8d, 0xb6, 0x36, 0x17, 0xe6 } };
const IID s_audioEndpointVolumeInterface =
	{ 0x5cdf2c82, 0x841e, 0x4546, { 0x97, 0x22, 0x0c, 0xf7, 0x40, 0x78, 0x22, 0x9a } };

template<typename T>
void releaseInterface(T*& interfacePointer)
{
	if (interfacePointer)
	{
		interfacePointer->Release();
		interfacePointer = nullptr;
	}
}
}

bool WindowsAudioManager::setOutputMuted(bool muted)
{
	const auto comResult = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
	const bool shouldUninitialize = comResult == S_OK || comResult == S_FALSE;
	if (FAILED(comResult) && comResult != RPC_E_CHANGED_MODE)
	{
		InternetControlLog::write(QStringLiteral("Audio COM initialization failed: 0x%1")
							  .arg(static_cast<unsigned long>(comResult), 8, 16, QLatin1Char('0')));
		return false;
	}

	IMMDeviceEnumerator* enumerator = nullptr;
	IMMDeviceCollection* devices = nullptr;
	HRESULT result = CoCreateInstance(s_mmDeviceEnumeratorClass, nullptr, CLSCTX_ALL,
									  s_mmDeviceEnumeratorInterface,
								  reinterpret_cast<void**>(&enumerator));
	if (SUCCEEDED(result))
	{
		result = enumerator->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &devices);
	}

	bool success = SUCCEEDED(result);
	UINT deviceCount = 0;
	if (success)
	{
		result = devices->GetCount(&deviceCount);
		success = SUCCEEDED(result);
	}

	UINT changedDevices = 0;
	bool allEndpointsSucceeded = true;
	for (UINT index = 0; success && index < deviceCount; ++index)
	{
		IMMDevice* device = nullptr;
		IAudioEndpointVolume* volume = nullptr;
		result = devices->Item(index, &device);
		if (SUCCEEDED(result))
		{
			result = device->Activate(s_audioEndpointVolumeInterface, CLSCTX_ALL, nullptr,
								  reinterpret_cast<void**>(&volume));
		}
		if (SUCCEEDED(result))
		{
			BOOL currentMuted = FALSE;
			result = volume->GetMute(&currentMuted);
			if (SUCCEEDED(result) && currentMuted != (muted ? TRUE : FALSE))
			{
				result = volume->SetMute(muted ? TRUE : FALSE, nullptr);
				if (SUCCEEDED(result))
				{
					++changedDevices;
				}
			}
		}
		if (FAILED(result))
		{
			allEndpointsSucceeded = false;
		}
		releaseInterface(volume);
		releaseInterface(device);
	}

	releaseInterface(devices);
	releaseInterface(enumerator);
	if (shouldUninitialize)
	{
		CoUninitialize();
	}

	if (!success || !allEndpointsSucceeded || deviceCount == 0)
	{
		InternetControlLog::write(QStringLiteral("Audio endpoint mute operation failed or found no active output devices"));
		return false;
	}

	if (changedDevices > 0)
	{
		InternetControlLog::write(QStringLiteral("Audio output %1 on %2 active device(s)")
							  .arg(muted ? QStringLiteral("muted") : QStringLiteral("released"))
							  .arg(changedDevices));
	}
	return true;
}
