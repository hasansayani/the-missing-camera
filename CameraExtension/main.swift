import CoreMediaIO
import Foundation

// Lens Camera: a CoreMediaIO Camera Extension. Lens pushes its processed frames into the
// sink stream; every app that opens "Lens Camera" (FaceTime, Zoom, Meet…) reads the source stream.
let providerSource = LensProviderSource(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
