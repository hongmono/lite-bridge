package com.litebridge.android;

oneway interface IClipCallback {
    void onText(String text);

    /** The read end of a pipe that streams the copied image; the receiver closes it. */
    void onImage(in ParcelFileDescriptor image, String mimeType);

    void onError(String message);
}
