import HoldMicAudio

let hardware = Hardware()
let inventory = hardware.inventory()
let defaultInput = hardware.defaultInputObject
print("Inputs: \(inventory.devices.count)  (* default)")
for input in inventory.devices {
    let marker = input.object == defaultInput ? "*" : " "
    print("\(marker) \(input.name) [\(input.channels) ch]\(input.supportsControl ? "" : " (no writable mute or gain)")")
    hardware.diagnostics(input).forEach { print($0) }
}
for issue in inventory.issues { print("Warning: \(issue)") }
