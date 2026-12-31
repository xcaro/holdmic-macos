import Foundation
import HoldMicCore
import HoldMicAudio

guard CommandLine.arguments.count == 2,
      let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
      CommandLine.arguments[1] == support.appendingPathComponent("HoldMic").path else { exit(1) }

let hardware = Hardware()
WatchdogService.run(folder: support.appendingPathComponent("HoldMic"), io: hardware, inventory: hardware.inventory)
