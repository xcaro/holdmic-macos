import HoldMicAudio

let hardware = Hardware()
let inventory = hardware.inventory()
print("Inputs: \(inventory.devices.count)  (* default)")
for input in inventory.devices {
    let marker = input.isDefault ? "*" : " "
    let kind = input.isVirtual ? " [Virtual]" : ""
    print("\(marker) \(input.name) [\(input.channels) ch]\(kind)\(input.supportsControl ? "" : " (no writable mute or gain)")")
    hardware.diagnostics(input).forEach { print($0) }
}
for issue in inventory.issues { print("Warning: \(issue)") }
