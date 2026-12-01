#include "uvc.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>

enum { kVendor = 999, kProduct = 63037 };   // Opal C1

static IOUSBDeviceInterface **device;
static UInt8 interfaceNumber, unitID[2];

static void close_camera(void) {
    if (device) (*device)->Release(device);
    device = NULL;
}

static int open_camera(void) {
    if (device) return 0;
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOUSBDeviceClassName), &iterator)) return -1;
    io_service_t service;
    while (!device && (service = IOIteratorNext(iterator))) {
        IOCFPlugInInterface **plugin = NULL;
        SInt32 score;
        kern_return_t kr = IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID,
                                                             kIOCFPlugInInterfaceID, &plugin, &score);
        IOObjectRelease(service);
        if (kr || !plugin) continue;
        IOUSBDeviceInterface **candidate = NULL;
        (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&candidate);
        (*plugin)->Release(plugin);
        if (!candidate) continue;
        UInt16 vendor = 0, product = 0;
        (*candidate)->GetDeviceVendor(candidate, &vendor);
        (*candidate)->GetDeviceProduct(candidate, &product);
        if (vendor == kVendor && product == kProduct) device = candidate;
        else (*candidate)->Release(candidate);
    }
    IOObjectRelease(iterator);
    if (!device) return -1;

    // Find the VideoControl interface, camera terminal and processing unit IDs.
    IOUSBConfigurationDescriptorPtr config = NULL;
    if ((*device)->GetConfigurationDescriptorPtr(device, 0, &config) || !config) { close_camera(); return -1; }
    const UInt8 *p = (const UInt8 *)config, *end = p + USBToHostWord(config->wTotalLength);
    int inControl = 0, found = 0;
    while (p + 2 <= end && p[0] >= 2 && p + p[0] <= end) {
        if (p[1] == 0x04 && p[0] >= 9) {
            inControl = p[5] == 0x0E && p[6] == 0x01;
            if (inControl) interfaceNumber = p[2];
        } else if (inControl && p[1] == 0x24) {
            if (p[2] == 0x02 && p[0] >= 8 && (p[4] | p[5] << 8) == 0x0201) { unitID[UVC_CAMERA_TERMINAL] = p[3]; found |= 1; }
            if (p[2] == 0x05) { unitID[UVC_PROCESSING_UNIT] = p[3]; found |= 2; }
        }
        p += p[0];
    }
    if (found != 3) { close_camera(); return -1; }
    return 0;
}

static int request(int in, int code, int unit, int selector, UInt8 *data, int length) {
    for (int attempt = 0; attempt < 2; attempt++) {
        if (open_camera()) return -1;
        IOUSBDevRequest r = {0};
        r.bmRequestType = USBmakebmRequestType(in ? kUSBIn : kUSBOut, kUSBClass, kUSBInterface);
        r.bRequest = code;
        r.wValue = (UInt16)(selector << 8);
        r.wIndex = (UInt16)(unitID[unit] << 8 | interfaceNumber);
        r.wLength = length;
        r.pData = data;
        IOReturn result = (*device)->DeviceRequest(device, &r);
        if (result == kIOReturnSuccess) return 0;
        // Stale handle after a replug: reopen once. A stall just means "not allowed right now".
        if (result == kIOUSBPipeStalled) return -1;
        close_camera();
    }
    return -1;
}

int uvc_available(void) { return open_camera() == 0; }

int uvc_get(int unit, int selector, int code, int length, int *value) {
    UInt8 data[4] = {0};
    if (request(1, code, unit, selector, data, length)) return -1;
    *value = data[0] | data[1] << 8 | data[2] << 16 | data[3] << 24;
    return 0;
}

int uvc_set(int unit, int selector, int length, int value) {
    UInt8 data[4] = {value & 0xFF, (value >> 8) & 0xFF, (value >> 16) & 0xFF, (value >> 24) & 0xFF};
    return request(0, 0x01, unit, selector, data, length);
}
