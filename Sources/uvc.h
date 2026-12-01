// Minimal UVC control access for the Opal C1 over IOKit.
#ifndef uvc_h
#define uvc_h

enum { UVC_CAMERA_TERMINAL = 0, UVC_PROCESSING_UNIT = 1 };
enum { UVC_GET_CUR = 0x81, UVC_GET_MIN = 0x82, UVC_GET_MAX = 0x83, UVC_GET_DEF = 0x87 };

/// 1 if the camera is connected and reachable.
int uvc_available(void);
/// Reads a control value. Returns 0 on success.
int uvc_get(int unit, int selector, int request, int length, int *value);
/// Writes a control value. Returns 0 on success.
int uvc_set(int unit, int selector, int length, int value);

#endif
