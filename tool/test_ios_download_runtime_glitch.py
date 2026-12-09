import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as directory:
    root = pathlib.Path(directory)
    modules = {
        'UIKit': '''
@_exported import Foundation
public typealias UIBackgroundTaskIdentifier = Int
public extension Int { static let invalid = -1 }
public class UIApplication {
  public static let shared = UIApplication()
  public enum State { case active, background }
  public var applicationState = State.active
  public var backgroundTasks = 0
  public var expirations = [() -> Void]()
  public func beginBackgroundTask(withName: String, expirationHandler: (() -> Void)?) -> UIBackgroundTaskIdentifier {
    backgroundTasks += 1; expirations.append(expirationHandler ?? {}); return backgroundTasks
  }
  public func endBackgroundTask(_ id: UIBackgroundTaskIdentifier) { backgroundTasks -= 1 }
}
''',
        'BackgroundTasks': '''
@_exported import Foundation
public class BGTask {
  public var expirationHandler: (() -> Void)?
  public var result: Bool?
  public func setTaskCompleted(success: Bool) { precondition(result == nil); result = success }
}
public class BGContinuedProcessingTask: BGTask {
  public let progress = Progress(totalUnitCount: 0)
  public var subtitle = ""
  public func updateTitle(_ title: String, subtitle: String) { self.subtitle = subtitle }
}
public class BGContinuedProcessingTaskRequest {
  public enum Strategy { case fail, queue }
  public var strategy = Strategy.queue
  public var lastStrategy: Strategy?
  public init(identifier: String, title: String, subtitle: String) {}
}
public class BGTaskScheduler {
  public static let shared = BGTaskScheduler()
  public var launches = [BGContinuedProcessingTask]()
  public var rejected = false
  public var deferred = false
  public var cancellations = 0
  public func launch() {
    let task = BGContinuedProcessingTask(); launches.append(task); handler?(task)
  }
  public var registrations = 0
  private var handler: ((BGTask) -> Void)?
  public func register(forTaskWithIdentifier: String, using: DispatchQueue?, launchHandler: @escaping (BGTask) -> Void) -> Bool {
    registrations += 1; handler = launchHandler; return true
  }
  public var strategies = [BGContinuedProcessingTaskRequest.Strategy]()
  public func submit(_ request: BGContinuedProcessingTaskRequest) throws {
    if rejected { throw NSError(domain: "Unavailable", code: 1) }
    strategies.append(request.strategy)
    if !deferred { launch() }
  }
  public func cancel(taskRequestWithIdentifier: String) { cancellations += 1 }
}
''',
    }
    for name, source in modules.items():
        path = root / f'{name}.swift'
        path.write_text(source)
        subprocess.run(['swiftc', '-emit-module', '-emit-library', '-module-name', name,
                        str(path), '-o', str(root / f'lib{name}.dylib')], check=True)
    (root / 'main.swift').write_text('''
import UIKit
import BackgroundTasks
let runtime = DownloadRuntimeGlitch.shared
let scheduler = BGTaskScheduler.shared
let app = UIApplication.shared
var changes = [Bool]()
runtime.changed = { changes.append($0) }
runtime.register()
runtime.register()
precondition(scheduler.registrations == 1)
runtime.update(remaining: 0, total: 0)
precondition(!runtime.active && scheduler.launches.isEmpty && app.backgroundTasks == 0)
runtime.update(remaining: 1, total: 1)
precondition(runtime.active && scheduler.launches.count == 1 && app.backgroundTasks == 1)
let single = scheduler.launches[0]
runtime.end()
precondition(!runtime.active && single.result == true && app.backgroundTasks == 0)
runtime.update(remaining: 3, total: 5)
let first = scheduler.launches[1]
precondition(first.progress.totalUnitCount == 5 && first.progress.completedUnitCount == 2)
runtime.update(remaining: 1, total: 1)
precondition(first.progress.totalUnitCount == 5 && first.progress.completedUnitCount == 4 && first.result == nil)
app.applicationState = .background
first.expirationHandler?()
RunLoop.main.run(until: Date().addingTimeInterval(0.02))
precondition(first.result == false && !runtime.active && app.backgroundTasks == 0)
let launched = scheduler.launches.count
runtime.update(remaining: 1, total: 5)
precondition(!runtime.active && scheduler.launches.count == launched && app.backgroundTasks == 0)
scheduler.rejected = true
app.applicationState = .active
runtime.update(remaining: 2, total: 2)
precondition(runtime.active && scheduler.launches.count == launched)
app.applicationState = .background
app.expirations.last?()
precondition(!runtime.active)
runtime.update(remaining: 2, total: 2)
precondition(!runtime.active && app.backgroundTasks == 0)
runtime.end()
scheduler.rejected = false
scheduler.deferred = true
app.applicationState = .active
runtime.update(remaining: 2, total: 2)
app.applicationState = .background
app.expirations.last?()
precondition(!runtime.active)
scheduler.launch()
precondition(runtime.active)
runtime.end()
precondition(scheduler.launches.last!.result == true)
app.applicationState = .active
runtime.update(remaining: 2, total: 2)
runtime.end()
precondition(scheduler.cancellations == 1)
scheduler.launch()
precondition(!runtime.active && scheduler.launches.last!.result == false)
precondition(scheduler.registrations == 1 && scheduler.strategies.allSatisfy { $0 == .queue })
scheduler.deferred = false
app.applicationState = .active
runtime.update(remaining: 1, total: 1)
runtime.update(remaining: 2, total: 2, owner: "translation")
let shared = scheduler.launches.last!
runtime.update(remaining: 0, total: 0)
precondition(runtime.active && shared.result == nil)
runtime.update(remaining: 0, total: 0, owner: "translation")
precondition(!runtime.active && shared.result == true)
print("Preparation runtime: lifecycle, expiry and independent download/translation ownership passed")
''')
    subprocess.run(['swiftc', '-I', str(root), '-L', str(root), '-lUIKit', '-lBackgroundTasks',
                    '-Xlinker', '-rpath', '-Xlinker', str(root),
                    str(ROOT / 'ios/Runner/DownloadRuntimeGlitch.swift'),
                    str(ROOT / 'ios/Runner/DownloadActivityStateGlitch.swift'),
                    str(root / 'main.swift'), '-o', str(root / 'check')], check=True)
    subprocess.run([str(root / 'check')], check=True)
