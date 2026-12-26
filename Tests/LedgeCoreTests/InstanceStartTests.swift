import Testing
@testable import LedgeCore

@Suite struct InstanceStartTests {
    private func decide(folderReady: Bool, private isPrivate: Bool, lock: InstanceStart.Lock) -> (start: InstanceStart, tries: Int) {
        var tries = 0
        let start = InstanceStart.decide(folderReady: folderReady, quitsWhenHomeUnusable: isPrivate) {
            tries += 1
            return lock
        }
        return (start, tries)
    }

    // Checks that the normal mode with no usable folder runs with no shared file, and never tries the lock.
    @Test func unusableFolderSharesNothingAndTriesNoLock() {
        for lock in [InstanceStart.Lock.acquired, .held, .failed] {
            let (start, tries) = decide(folderReady: false, private: false, lock: lock)
            #expect(start == .memoryOnly)
            #expect(!start.usesSharedFiles)
            #expect(tries == 0)
        }
    }

    // Checks that a private home that is not usable stops the app, with no lock try.
    @Test func unusablePrivateHomeQuits() {
        let (start, tries) = decide(folderReady: false, private: true, lock: .acquired)
        #expect(start == .quitUnusableHome)
        #expect(!start.usesSharedFiles)
        #expect(tries == 0)
    }

    // Checks the three lock results for a usable folder, in the normal mode and in private mode.
    @Test func usableFolderFollowsTheLock() {
        for isPrivate in [false, true] {
            // The instance that gets the lock uses the files.
            #expect(decide(folderReady: true, private: isPrivate, lock: .acquired).start == .sharedFiles(locked: true))
            // A lock that another instance holds stops this instance before it reads a file.
            let held = decide(folderReady: true, private: isPrivate, lock: .held).start
            #expect(held == .quitSecondInstance)
            #expect(!held.usesSharedFiles)
            // A system error of the lock does not stop the app: the socket probe is then the only check.
            #expect(decide(folderReady: true, private: isPrivate, lock: .failed).start == .sharedFiles(locked: false))
        }
    }

    // Checks the rule for each input: an instance uses the shared files only after one lock try.
    @Test func sharedFilesNeedALockTry() {
        for folderReady in [false, true] {
            for isPrivate in [false, true] {
                for lock in [InstanceStart.Lock.acquired, .held, .failed] {
                    let (start, tries) = decide(folderReady: folderReady, private: isPrivate, lock: lock)
                    #expect(tries == (folderReady ? 1 : 0))
                    if start.usesSharedFiles { #expect(tries == 1) }
                }
            }
        }
    }
}
