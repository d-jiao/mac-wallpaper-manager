// Temporary CI helper: keeps a virtual second display connected while it runs.
import AppKit

func makeVirtualDisplay(width: UInt32 = 1920, height: UInt32 = 1080) -> NSObject? {
    guard let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
          let displayClass = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
          let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
          let modeClass = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type
    else { print("virtual display: classes missing"); return nil }

    let descriptor = descriptorClass.init()
    descriptor.setValue("CI Second Display", forKey: "name")
    descriptor.setValue(width, forKey: "maxPixelsWide")
    descriptor.setValue(height, forKey: "maxPixelsHigh")
    descriptor.setValue(NSValue(size: NSSize(width: 600, height: 340)), forKey: "sizeInMillimeters")
    descriptor.setValue(0x1234, forKey: "productID")
    descriptor.setValue(0x5678, forKey: "vendorID")
    descriptor.setValue(1, forKey: "serialNum")
    descriptor.setValue(DispatchQueue.main, forKey: "queue")

    func alloc(_ cls: AnyClass) -> AnyObject {
        (cls as AnyObject).perform(NSSelectorFromString("alloc"))!.takeUnretainedValue()
    }
    typealias InitWithObject = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
    let initDisplay = NSSelectorFromString("initWithDescriptor:")
    guard let display = unsafeBitCast(displayClass.instanceMethod(for: initDisplay), to: InitWithObject.self)(alloc(displayClass), initDisplay, descriptor) as? NSObject
    else { print("virtual display: init failed"); return nil }

    typealias InitMode = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> AnyObject
    let initMode = NSSelectorFromString("initWithWidth:height:refreshRate:")
    let mode = unsafeBitCast(modeClass.instanceMethod(for: initMode), to: InitMode.self)(alloc(modeClass), initMode, width, height, 60)

    let settings = settingsClass.init()
    settings.setValue(0, forKey: "hiDPI")
    settings.setValue([mode], forKey: "modes")
    typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
    let apply = NSSelectorFromString("applySettings:")
    let ok = unsafeBitCast(displayClass.instanceMethod(for: apply), to: Apply.self)(display, apply, settings)
    print("virtual display: id \(display.value(forKey: "displayID") ?? "?"), applied \(ok)")
    return display
}

setvbuf(stdout, nil, _IOLBF, 0)
let display = makeVirtualDisplay()
withExtendedLifetime(display) {
    dispatchMain()
}
