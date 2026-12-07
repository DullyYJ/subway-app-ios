import XCTest
@testable import Gildongmu

/// 안드로이드 s500 따라잡기: 탄 버스 번호(rideJson bus) · 장면 도착 예정(sceneEta) · 출퇴근 환승역(via).
final class RideBusTests: XCTestCase {
    func testBusNosFollowsChosenLineNames() {
        let st = "{\"eta\":{\"nodes\":[{\"name\":\"a\",\"isBus\":true,\"lineName\":\"991\"},{\"name\":\"b\",\"isBus\":true,\"lineName\":\"991\"},{\"name\":\"c\",\"isSub\":true,\"isBus\":true,\"lineName\":\"공항철도\"},{\"name\":\"d\",\"isSub\":true,\"lineName\":\"인천1호선\"},{\"name\":\"e\",\"isBus\":true,\"lineName\":\"6\"},{\"name\":\"f\",\"isBus\":true,\"lineName\":\"6\"}]}}"
        XCTAssertEqual(RideLoop.busNos(st), "[\"991\",\"6\"]")          // 버스 구간 차례대로 · 같은 구간은 한 번 · 지하철은 뺀다
        XCTAssertEqual(RideLoop.busNos("{\"eta\":{\"nodes\":[{\"name\":\"x\",\"isSub\":true,\"lineName\":\"2호선\"}]}}"), "")
        XCTAssertEqual(RideLoop.busNos(""), "")
        XCTAssertEqual(RideLoop.busNos("{garbage"), "")
    }
    func testSceneEtaTakesLastValidMinute() {
        XCTAssertEqual(RideLoop.sceneEta([1_796_612_400_000, 1_796_613_012_345, NSNull()] as [Any]), 1_796_613_000_000)
        XCTAssertEqual(RideLoop.sceneEta([] as [Any]), 0)
        XCTAssertEqual(RideLoop.sceneEta(nil), 0)
        XCTAssertEqual(RideLoop.sceneEta([-5] as [Any]), 0)
    }
    func testParseVia() {
        XCTAssertEqual(CmCore.parseVia(Data("{\"ok\":true,\"route\":{\"from\":{},\"to\":{},\"via\":\"아라\"}}".utf8)), "아라")
        XCTAssertEqual(CmCore.parseVia(Data("{\"ok\":true,\"route\":{}}".utf8)), "")
        XCTAssertTrue(CmCore.pk.contains("via") && CmCore.pk.contains("eVia") && CmCore.isVia("eVia") && !CmCore.isVia("to"))
    }
}
