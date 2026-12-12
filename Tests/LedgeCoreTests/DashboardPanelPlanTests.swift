import Testing
@testable import LedgeCore

@Suite struct DashboardPanelPlanTests {
    // Checks that Off first ends typing and closes the web tile windows, and then orders the panel out.
    @Test func offPreparesThenDetaches() {
        #expect(DashboardPanelPlan.switched(on: false, hasTarget: true) == [.beforeOff, .detach])
    }

    // Checks that Off with no target still ends typing and closes the web tile windows.
    @Test func offWithNoTarget() {
        #expect(DashboardPanelPlan.switched(on: false, hasTarget: false) == [.beforeOff, .detach])
    }

    // Checks that On orders the panel in when a target exists, and does nothing with no target.
    @Test func onAttachesOnlyWithTarget() {
        #expect(DashboardPanelPlan.switched(on: true, hasTarget: true) == [.attach])
        #expect(DashboardPanelPlan.switched(on: true, hasTarget: false).isEmpty)
    }

    // Checks that a display refresh while the dashboard is off never orders the panel in, also at launch.
    @Test func refreshWhileOffNeverAttaches() {
        #expect(DashboardPanelPlan.refresh(dashboardOn: false, hasTarget: true, movedUnlocked: false).isEmpty)
        #expect(DashboardPanelPlan.refresh(dashboardOn: false, hasTarget: true, movedUnlocked: true).isEmpty)
        #expect(DashboardPanelPlan.refresh(dashboardOn: false, hasTarget: false, movedUnlocked: false) == [.detach])
    }

    // Checks that a display refresh while the dashboard is on keeps the steps from before the On/Off item.
    @Test func refreshWhileOn() {
        #expect(DashboardPanelPlan.refresh(dashboardOn: true, hasTarget: true, movedUnlocked: false) == [.attach])
        #expect(DashboardPanelPlan.refresh(dashboardOn: true, hasTarget: true, movedUnlocked: true) == [.detach, .attach])
        #expect(DashboardPanelPlan.refresh(dashboardOn: true, hasTarget: false, movedUnlocked: false) == [.detach])
    }
}
