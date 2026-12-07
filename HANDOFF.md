# 길동무 iOS — HANDOFF

최종 갱신: 2026-12-08 (오프닝 옮기기 — 아래 첫 절)

## 한눈에
- 부모 앱: 이 저장소(DullyYJ/subway-app-ios), SwiftUI. 안드로이드 원본은 DullyYJ/subway-app (branch native-shell).
- 키즈 앱: DullyYJ/gildongmu-kids-ios (SwiftUI 1차 완성, 시뮬레이터 실행 확인: 가족대화·퀘스트·홈 장면·설정). CI가 이 저장소를 `parent/`로 받아 tools/vendor.sh로 Core·UI·Scene·chars3d를 복사해 쓴다.
- 원칙: 앱은 그리기만, 계산은 엔진(서버). 화면 JSON은 Cloudflare Worker가 내려준다. 메인 스레드 부하 0.
- 맥이 없으므로 모든 빌드는 GitHub Actions(macos-latest).

## 2026-12-08 오프닝(켤 때 친구들 인사) 옮기기 + 광고 칸 합치기 (YJ: "모든것을 똑같이 해줘")
- **오프닝**(안드로이드 s299 OpenCore · OpenView · OpenHost · OpenWx → `Sources/Core/OpenCore.swift`(OpenCore + OpenWx) · `Sources/UI/OpenView.swift`): 켤 때 한 번, 2초 또렷이 + 0.7초 동안 앱 화면으로 녹아든다(친구 · 글이 먼저, 바탕이 뒤따라). 대본은 앱에 든 `Resources/open.json`(안드로이드 assets/open.json 과 같은 파일) — 시간대 7칸 · 8마리 중 셋 무작위(방금 조합 피함, `open_last` · 안드로이드와 같은 난수 JRandom(mix(seed))) · 자리별 연기 · 전용 동작(쮸르 먹기 · 베비히포 꽃/신발) · 이름표 · 말풍선 · 하트/반짝이/음표/잎/음식/Z 효과 · 하늘/해/달/별/구름 · 비/눈/안개. 화면 전체 불투명 파스텔 화이트(밤 칸은 하늘 맨 위색), 배경은 화면 아래 40% 띠(위쪽 40pt 번짐), 제목은 바닥에서 65%. 누르면 바로 닫힌다. 그리기는 SwiftUI Canvas + TimelineView(.animation), 캐릭터 시트는 뒤에서 읽고(Chars.file — 베비히포 신발) 칸 값은 GwSim.cfg · sleepCfg(안드로이드 WidgetSim 과 같은 값).
- **날씨**: `SceneDriver.apply` 가 엔진 장면의 `look.wxKnown` 일 때 `OpenWx.save(look.wk)` → 다음에 켤 때 6시간 안의 날씨를 `OpenCore.withWeather` 로 입힌다(없으면 맑은 그림).
- **광고 칸**: 광고가 있으면 화면 아래 20%(홈 막대 위)를 광고 칸으로 비우고 오프닝은 그 위 칸 안에 그린다(안드로이드 OpenView 와 같은 배치). 광고 칸을 누르면 닫고 링크 · 그 밖은 닫기만. 탑승 안내 중이면 광고 없이 오프닝만. 지난번의 임시 `SplashAdView`(앱 이름 위 광고)는 없앴다.
- CI 화면 찍기(`-skipSetup`)는 오프닝 없이 연다. 시험 `OpenCoreTests`(OpenJvmTest 와 같은 기준).

## 2026-12-07 안드로이드 s500~s505 따라잡기 (YJ: "ios버전도 똑같이 모든기능 구현해줘")
- **s504 지나간 버스 카운트다운**(`BusCd.cdHold` · NodeView6): 흐르던 카운트다운이 이미 다 됐거나 60초 안이고, 몇 번째전은 그대로인데 새 값이 더 길면(5분 안) 처음부터 다시 세지 않는다(공공 API 의 낡은 스냅샷 = 지나간 차). 정거장 수가 바뀌면 · 아직 한참 남은 차의 늘어난 값은 그대로. 시험 `BusCdTests`(+2, 안드로이드 ScreenJvmTest 와 같은 값).
- **s505 다른 탭을 다녀오면 시간만 줄인다**(MapModel `holdCached` · `busHeld`): iOS 는 탭을 옮길 때마다 MapTab 이 새로 만들어져 곧바로 다시 받았다(숫자가 처음으로 돌아감). 이제 이번 실행에서 받은 같은 자리 · 같은 보기 화면이 5분 안이면 다시 받지 않고 기억해 둔 화면에서 시간만 줄인다(버스/지하철을 바꿨다 돌아와도 같음). 5분이 지나면 평소 박자, 위치가 55m 넘게 바뀌면 · 당겨서 새로고침하면 바로 새로. 앱을 새로 켰을 때는 붙들지 않는다(`busSession`).
- **s502 QR 링크 확인창**(KidsHub `pairAsk` · `confirmPair`): 밖에서 연 `gildongmu-kids://pair?k=` 링크는 '길동무 패밀리와 연결할까요?' 확인창의 [연결] 뒤에만 잇는다(안드로이드 confirmKidsJoin 과 같은 글). 앱 안 QR 찍기는 그대로. 안드로이드의 LaunchKey(밖에서 여는 인텐트 위조 막기)는 iOS 에 해당 구조가 없다(알림 · 위젯은 앱 안에서만 처리).
- **s500 탄 버스 번호 · 환승 대기 장면 · 출퇴근 환승역**: `RideLoop.rideJson` 에 `bus:["991",…]`(state.eta.nodes 의 lineName, `busNos`) → 결과 카드 · 브리핑이 고른 번호로(엔진 resRideBus). `sceneJson` 에 `xw`(환승역에서 다음 열차 기다리는 장면) · `eta`(s456 도착 예정, 빠져 있던 것). 출퇴근: `CmCore.pk` 에 `via` · `eVia`(지하철역 이름만, 버스 · 장소는 찾지 않음 — CpkCore), 설정 사실 `cmv:1` → 엔진이 '+ 환승할 역 정하기' 를 그린다. [출근하기] = `/commute-brief` route.via(`CmCore.parseVia`) → `HomeModel.setVia` → 그때의 출발 · 도착이 그대로일 때만 경로 질의에 `&via=`. 탑승 중 앞 열차 규칙(②④)은 iOS 가 /ride-standby 를 부르므로 운영 엔진 그대로. 시험 `RideBusTests`.
- **s501 시작 화면 직접 광고**(`Sources/Core/AdCore.swift` · `Sources/UI/SplashAd.swift`): 안드로이드와 같은 규칙(https 만 · 그림 종류 · 1.5MB · 크기/비율 검사 · 줄여 읽기 · 하루 횟수 · 비중 돌림 · 20분에 한 번 목록 · 켜고 5초 뒤 받기 · 받아 둔 그림만). 켤 때 한 번(탑승 안내 중 · 가족 화면으로 켤 때 제외) 전체 화면 위 아래 20% 칸에 광고 + '광고' 표시, 위쪽은 '우리들의 길동무'. 2초 뒤 0.7초 녹아 사라짐 · 광고 칸을 누르면 링크, 그 밖은 닫기. 서버 KV `app-ad` 가 비어 있어 지금은 뜨지 않는다. (2026-12-08: 오프닝을 옮겨 광고는 그 아래 칸으로 합쳤다.) 시험 `AdCoreTests`(AdJvmTest 와 같은 값).
- s503(맛집 추천 1km)은 엔진만 — 앱 변경 없음.

## 2026-12-07 기능 대조 2차 (YJ: "다른 기능도 똑같은지 점검 및 구현해줘")
- **대조 방법**: 엔진(engine/*.js)이 내보내는 모든 행동(act v)을 뽑아 안드로이드(native/shell)와 iOS 가 각각 처리하는지 글자 그대로 비교 + 안드로이드 HANDOFF s461~s499 의 앱 쪽 항목 대조. 안드로이드만 처리하던 것: `mp.find` · 지하철 `mp.loc` · `rd.stop` · `rh.ld.m./g.` · `rh.room.` (`wk.*` 는 안드로이드도 안 쓰는 옛 도보 시트라 제외).
- **홈 · 경로 결과(HomeTab)**:
  - 경로 찾기 두 단계(안드로이드 goRoute · RouteFetchCore): `&live=0` 빠른 응답을 먼저 그리고 엔진 `follow.next == "full"` 이면 전체를 한 번 더(바꿔 끼우기 — 보던 탭 그대로). 같은 출발 · 도착은 지난 결과를 먼저(SWR: 8초 안 그대로 · 10분 안 먼저 보이고 뒤에서 새로).
  - '예상' 버스 구간 다시 받기(retryEstimated): `follow.retry` 간격마다 `&pm · &pa` 로 다시 받아 `follow.better` 일 때만 바꾼다. 기준시각을 고른 경우 · 장거리 편이 든 결과는 하지 않는다.
  - 결과 카드 공지 · 지연 제보: 결과 `info.sec` 노선으로 `/line-notices` · board `/lalerts` 를 받아 사실 `off · al` 로(60초 안 다시 안 받음).
  - 장거리 다른 편(`rh.ld.m.<i>` 수단 · `rh.ld.g.<i>` 등급): 엔진 `info.ld` 질의를 지난 탐색(lastQs)에 붙여 다시 받아 사실 `ld2` 로. 받은 편은 기억해 두고 다시 누르면 바로.
  - `rh.room.<i>` 노선 방 보기 → 커뮤니티 소통방 그 노선 방(`chat_sel` · `cc_mode=chat`). 세부경로 시트 `rd.stop`(탑승 안내 종료). 확정한 경로는 `rh.close` 로 닫지 못한다(안드로이드 R_LOCK 과 같은 안내).
- **노선도(MapTab · MetroMap)**:
  - 지하철 역 검색(머리줄 입력칸 `mq`, 엔터 `mp.find`): 엔진 `info.find` 역으로 노선도를 옮기고(배율 css 1.6 이상) 그 역 팝업을 연다. 못 찾으면 "'○○' 역을 찾지 못했어요". 지하철 `📍 내 위치`(`mp.loc`): 위치 확인 → `info.near` 가장 가까운 역으로. `MetroData.findLabel` = 안드로이드와 같은 규칙(띄어쓰기 무시 · 같은 이름 먼저 · 포함).
  - 버스: 요청에 `svo:1`(서버 조기 반환) · `nf`(새로고침은 정류장 목록도 새로 — 같은 칸 1분 안은 보관본) · `fl`(세 번 다시 받아도 빈 곳은 '다시 시도 ›') · `nx`(방향 이름 표, 기기 `bnx` 최대 400) · `ord`(`map_busord`). 응답 `bres`(서버가 받아 준 본문)를 모아 두고 `r` 목록은 버린다. 서버가 못 받은 곳(`svf`)은 1.5 · 3 · 4.5초 뒤 다시, '비어 있음' 도착정보는 1.5~12초 간격 여섯 번까지 조용히 다시. `mp.rt`(다시 시도)는 정류장 목록을 두고 도착정보 · 경유노선만 다시.
- **주변 정류장 카드 끌어서 순서 바꾸기**(안드로이드 ScreenView ReorderHost · MapCore.reorderNear, `BusReorder` in NodeView6): 카드를 0.42초 꾹 → 편집 모드(카드 ±0.8° 흔들림 · 첫 카드 위에 엔진이 준 `rol` 글 + `rod` [완료]) → 카드를 끌면 1.03배 + 그림자로 따라오고 다른 카드가 0.18초에 비킨다 → 놓으면 열쇠 목록을 `map_busord` 에 저장(요청 `ord`)하고 받아 둔 도착정보 `a · t · g` 번호를 새 순서로 옮긴 뒤 다시 그린다. 편집 중에는 카드 위 끌기가 카드 옮기기, 카드 사이 빈 곳 끌기가 목록 스크롤. 안드로이드의 '끝에 닿으면 목록이 따라 밀림'은 아직 없다.
- **아직 다른 것**: 장거리 편 미리 받기(maybePrefetchLd)는 누를 때 받는다.

## 2026-12-06 안드로이드 s485~s499 따라잡기 (YJ: "ios부분도 안드로이드와 똑같이 모든 부분을 구현해줘. 길동무 부터")
- **서버 쪽(s488 · s489 · s498 · s499 탑승 알림 규칙 · 9호선 급행 · express 표시)**: iOS 탑승 루프는 /ride-standby 를 부르므로 운영 엔진(s499)이 그대로 적용된다 — 앱 변경 없음. s487 '타자마자 울림' · '새 경로가 옛 루프를 바꿈'(RideLoop.start 가 stop 부터)도 이미 같다.
- **두덩 시트(s495 · s496)**: Resources/chars3d 의 dudung · _act · _intro · _pose 4장 교체(e0ceeaf).
- **남은 시간 알림(s486, `Sources/Core/WlCore.swift`)**: 설정 첫 화면 사실에 `wlc · wleft · wl`, pgs 에 `wl`. 카드의 [+ 추가] · 항목 → `Host.wlPop`(DlgCard, 엔진 p=wl) · 이름 칸(`wln`) · 오전/오후 · 시 · 분 · 요일 · 저장/삭제. 저장하면 `CommuteAlarm.shareWidget`. 시험 `WlCoreTests`.
- **출퇴근 장소 지도 팝업(s491 · s492 · s493, `CpkCore.swift`)**: 사실 `cmm:1` → 엔진이 네 칸을 `cpk.open.<k>` 단추로 → `Host.cpkPop`(엔진 p=cpk). 입력칸 `cpkq`(150ms 뒤 /suggest 버스 · 장소, 2글자 이상) · 후보 · 고르는 지도(tmap `pk:1`: 끌기 · 두 손가락 확대 · ± · 한 번 누르면 `cpk.map`, `TmapNode.pkKeep` 으로 다시 그려도 보던 자리 · 배율 유지) · 지도 점은 카카오 동 이름("○○동 부근"). 저장: 지하철 = 이름만 · 버스 `…,1` · 장소/지도 `…,2`(엔진에 `pt:true`, `CmCore.placeGeo`). 시험 `CpkCoreTests`.
- **출퇴근 준비(s490, `PrepCore.swift` · `Sources/Ride/PrepWatch.swift`)**: 브리핑 알림에 단추 — 알림 종류(`categoryIdentifier`) `cm.morn` · `cm.eve`([출근하기]/[퇴근하기]) · 도착지가 있으면 `cm.morn.p` · `cm.eve.p`(+ [출근 준비]/[퇴근 준비]) · 결과 `cm.res`([경로 보기]) · 대기 `cm.wait`([취소]). `CommuteAlarm.registerCategories` 를 앱 시작 때 한 번. [출근 준비]는 앱을 여는 단추 → `PrepWatch.arm` 이 위치 받기 시작(`allowsBackgroundLocationUpdates` — '항상 허용' 없이 앱을 내려도 파란 표시와 함께 이어 받음). 판정 규칙(반경 `cm_rad` 기본 200m · 안이면 나갈 때 · 밖이면 들어올 때 · 정확도 > 반경/2 빼기 · 연속 2번 · 90분 · 간격 60/15/10초)은 안드로이드 PrepCore 그대로. 결과는 엔진 /commute-brief(eta:1) 글로 [경로 보기] 알림. 안드로이드의 계속 떠 있는 알림은 조용한 알림 한 장(`prep.wait`, interruptionLevel passive)으로 대신. 탑승 안내가 시작되면 끈다(`RideLoop.start` → `PrepWatch.stopForRide`). 앱이 완전히 꺼지면 되살리지 않는다(안드로이드와 같다). 시험 `PrepCoreTests`(PrepJvmTest 와 같은 값).
- **위젯 남은 시간 글(s485 · s486 · s494, `Shared/WidgetLeft.swift` · `Shared/WidgetShare.swift` · `GwGeo.setSub`)**: 캐릭터 시계 위젯 시계 아래 '퇴근까지 00시간00분'(내 알림이면 '이름까지'). 앱이 App Group(`group.com.dullyyj.subway.ios`)에 설정(켬 · 출퇴근 시각 · 요일 · 내 알림)을 적고, 위젯이 엔진 /commute-alarm {op:'wscene', left:true, wl} 의 lt 를 받아(6시간 · 같은 설정이면 다시 안 받음 · 통신 실패 땐 받아 둔 것) 분마다 글을 바꾼다. 크기는 안드로이드 s494 와 같은 식(최대 26pt · 한 줄 · 좁은 세로형만 두 줄, 실제 글꼴로 폭을 잼). project.yml 에 두 대상 모두 App Group 권한을 넣었다. **★ 무료 Apple ID · 서명 없는 IPA(ipa.yml 은 CODE_SIGNING_ALLOWED=NO 라 권한이 바이너리에 안 들어감)에서는 그룹이 없어 글이 안 보인다** — 그때 앱 · 위젯의 다른 것은 그대로(`WidgetShare.available` 이 false 면 아무것도 안 함). 시험 `WidgetLeftTests`(WidgetLeftJvmTest 와 같은 값).
- **무음일 때도 소리(s487 nloud, `Sources/Ride/RideAlarm.swift`)**: 알림 설정 팝업 사실에 `nloud`(저장 `ride_loud`) → 엔진이 스위치를 그린다. 켜면 탑승 알림의 알림 소리를 빼고 앱이 직접 오디오 재생 길(.playback — 무음 스위치 영향 없음)로 4초 '삐삐' + 진동. 아이폰은 무음 스위치 상태를 알 수 없어 소리 모드에서도 앱 소리로 울린다(두 번 울리지 않음). UIBackgroundModes 에 audio 추가.
- **배터리(s497)**: 앱이 뒤에 있으면(탑승 안내 · 출퇴근 준비로 살아 있어도) 홈 30초 박자 · 새 대화 5초 · 소통방 롱폴 · 노선 위치 8초 박자를 쉰다(`applicationState == .active` 일 때만).
- 위젯 공유 설정은 앱이 앞으로 올 때마다 · 출퇴근/내 알림을 바꿀 때 `CommuteAlarm.shareWidget`(바뀐 게 있을 때만 위젯 다시 그리기).

## 2026-11-27 안드로이드와 똑같이 맞추기 (YJ: "모든 기능 똑같이 · 맥북 없이 IPA 로 설치해서 시험")
- **IPA**: `.github/workflows/ipa.yml` — main 푸시마다 서명 없는 실기기 IPA 를 만들어 GitHub 릴리스 `ios-latest`(prerelease)에 올린다. `Gildongmu-unsigned.ipa`(위젯 확장 포함) · `Gildongmu-noext.ipa`(확장 뺀 것 — 무료 Apple ID 로 확장 서명이 안 될 때). 윈도우에서 Sideloadly 로 내 Apple ID 서명 후 설치(7일마다 다시, USB 케이블, 개발자 모드 켜기). `gh release view` 는 GraphQL 이 막혀 `gh api repos/DullyYJ/subway-app-ios/releases/tags/ios-latest` 로 확인.
- **서버는 공용**: route-v2 엔진 서버는 안드로이드 · iOS 가 같이 쓴다(YJ: "서버는 최신이니까 건들지마" — 엔진 배포는 요청 없이 하지 않는다).
- 옮긴 것(안드로이드 대응 파일): 쇼핑 상품 누르면 그림 + '쿠팡앱으로 연결하시겠습니까?' 카드(ShellActivity.shopGo → Host.handle open / ShopModel) · 경로 이탈 팝업(rerouteAsk → HomeModel.rerouteAsk) · 잠깐 뜨는 안내 카드(pop → Host.showPop) · 하차 7분 전 추천 흐름 전체(RideCore.recoBody · RecoNotify · ShopRecent · RecoGo → Sources/Ride/RecoFlow.swift, 앱이 앞이면 팝업·아니면 알림) · 중간 환승 버스 고르기(legAsk · busSwap → HomeModel.legAsk · RideLoop.board/busSwap/applySwap) · 출퇴근 브리핑 알림(CmCore · CommuteAlarm → Sources/Core/CmCore.swift · Sources/Ride/CommuteAlarm.swift · SettingsTab 의 cm 패널 · Host.cmb 브리핑 창 · NotifRouter) · 처음 설치 승인 순서(알림 → 위치 안내 locd → 위치 허용; Sources/Core/FirstRun.swift).
- 출퇴근 알림의 아이폰 차이: 알림이 울릴 때 앱이 코드를 못 돌린다(안드로이드는 알람 때 /commute-brief 를 받아 띄움). 그래서 /commute-alarm 이 준 시각마다 로컬 알림(최대 14+14, 식별자 `cm.morn.N`/`cm.eve.N`)을 걸고, 12시간 안의 가장 가까운 알림만 앱을 열 때 엔진 글로 본문을 채운다. 나머지는 짧은 안내 글 → 알림을 누르면 그때 엔진 글을 새로 받아 가운데 창에 보인다(Host.cmbOpen). 앱을 열 때마다(scenePhase active) 4주 창을 다시 민다. '지금 미리보기' 는 `cm.test` 로 1초 뒤 알림.
- 설정 화면 사실: `cm`/`cmi`/`cmh`/`cmf`(CmCore.inlineFacts)/`pgs:["cm"]` 를 실어 엔진이 출퇴근 패널을 설정 화면 안에 펼치게 한다. 장소 입력칸(inbar key `cmp.*`)은 focus/blur/input 을 알리고(NodeView3.InbarNode), 버스정류장 후보는 `/suggest?k=b`(CommuteAlarm.busSearch).
- 시험 인자: `-skipSetup` = 처음 설치 승인(알림·위치 안내)을 건너뜀(CI 화면 찍기용, ios.yml 의 모든 simctl launch 에 붙어 있다).
- 아직 안 옮긴 것(우선순위 순): 화면 동작 대조, 테마·글꼴·여백·애니메이션 화면 대조(스크린샷 나란히), 위젯(안드로이드 6종 · iOS 는 Live Activity 1종), 푸시(APNs — 유료 Apple 계정 필요), 구독(StoreKit — 상품 설정 필요), PerfLog, 개발자 도구(dev 페이지), 갤럭시 전용 안내(sam/ovl/bat — iOS 해당 없음).
- 단위 시험 추가: CmCoreTests · RideSwapTests · ParseTests.testShopCardActionCarriesNameAndImage.

## 장면 엔진 이식 (Sources/Scene)
안드로이드 SceneCore(Java)를 1:1로 Swift로 옮겼다. 전부 타입체크 통과.

| 파일 | 역할 |
|---|---|
| SceneCv / SceneUtil / SceneModel / SceneArt / ScenePlaces / ScenePlatform | 그리기 프로토콜(CGCv=CoreGraphics), 헬퍼, 모델, 배경·장소 |
| SceneCore / SceneCoreDraw / SceneCoreRun / SceneFx | 엔진 본체(배치·그리기·실행·효과) |
| SceneActs / SceneActs2 / SceneActs3 | 캐릭터 동작 전체(개·강아지·고양이·두더지·독수리·올챙이·판다·하마·날씨·낙하 등) + CELLS 표 |
| SceneTrain | 지하철 객실 장면(승객·문·LED·벤치) |
| SceneHello | 3초 꾹 누르기 인사 대본(Plan), JavaRandom(java.util.Random 동일 수열) |
| Chars | 신발 20분 회전, 시트 키 |
| SceneHaptics | Core Haptics 표 + 플레이어 |
| SceneDriver | 싱글톤. NSRecursiveLock으로 엔진 진입점 보호, 시트(webp) 로드, 터치·레이아웃·프레임 |
| SceneView | SwiftUI Canvas(비동기) + UIKit 터치층 + 태그 캡슐 |

연결 지점: `Sources/UI/NodeView7.swift`의 `SceneNode`(kind "scene")가 `SceneView(json: node.str("sc"))`를 그린다.
캐릭터 시트: `Resources/chars3d`(webp 43장). project.yml이 폴더 리소스로 번들한다.

변환 규칙 메모: Java `%`(double)=truncatingRemainder, Math.round=`jr`, 32비트 int 해시는 Int32 wrapping(`hsh`/`javaHash`), `A_(S,name,dur,ini,step,end)` 클로저 시그니처 유지, `mkGfx`.

## 검증 현황
- 2026-11-07 전체 빌드(0a223ce) 성공, ios-ci-out/screenshot-1.png 에서 홈 '길동무 친구들' 장면(밤 도로·버스·자동차·캐릭터·말풍선) 실제 렌더 확인.
- 주의: 푸시가 겹치면 ios-ci-out 이 먼저 끝난 빌드로 덮어쓰이니, 커밋 라벨("ios CI 결과 <해시>")이 방금 푸시한 해시인지 확인할 것.

## 남은 일 (우선순위)
1. 밝은 모드(낮) 장면·터치·햅틱 확인(screenshot-2-dark 등).
2. (완료) 열차 장면 피드(LivePosStore→trainPos/trainClock), 3초 꾹 누르기 인사(SceneOpen+SceneNode 높이 확장). 남음: 혼잡도 카드 2번째 페이지, 실기기 햅틱 확인.
3. 위치·경로 흐름, 탑승 바 → Live Activity/Dynamic Island, APNs(FCM 대체), StoreKit 2(Play Billing 대체), 위젯.
4. 키즈 앱: 지도 탭, 다마고치 동작, APNs, 꾸미기/아이템.
5. 부모 앱 키즈 연동 2차(1차는 아래 '부모 ↔ 키즈 연동'): QR 스캐너(kl.scan), 푸시 토큰 `/p/ft`, 구독 잠금(kg.ok/LOCK_ROW), 호출 팝업(kx.open pop), 자녀 허브를 탭으로(지금은 설정 맨 위 '자녀 보기'), 지도 자녀 마커·`/p/loc`, 자녀 꾸민 모습 `/p/wear`→홈 장면, 가족대화 칸(`v=fam`).

## 부모 ↔ 키즈 연동
- 서버: Cloudflare Worker `gildongmu-kids`(D1). 부모는 `/p/*`, 아이는 `/c/*`. 연결 상태 변화는 long-wait로 즉시 반영.
- 부모 iOS 1차(Sources/Kids/KidsHub.swift, 부모 전용 폴더라 키즈 vendor 가 안 가져감): 부모 기기 등록(`/reg` role p, 키체인→UserDefaults 대체), `Host.handle` 이 `k..` 형 행동(kl. kh. kg. kr. kq. kx. kn. km. …)을 actPublisher tab "kids" 로 넘기면 KidsHubLayer 가 `/p/act` 로 보내고 돌려준 screen 을 시트로 그린다(화면 이름이 `kids` 면 허브). 허브는 `/p/screen?v=hub` + `/p/wait` 긴 대기. 설정 맨 위 줄은 `/p/setrow?kn=1`(연결 전엔 '길동무 키즈 연결' 한 줄), '개발자 도구' 카드 위에 끼움(SettingsView.withKids). 연결은 `/p/act v=kl.join t=키`, QR 은 `gildongmu-kids://pair?k=XXXXX-XXXXX`(project.yml CFBundleURLTypes + onOpenURL). 입력칸 글은 UserDefaults `field.<key>` 에서 모아 `f` 로 보냄. Host.swift 는 키즈 vendor 에도 가므로 타입 의존 없이 이름 판별(isKidsCall)만 한다.
- 부모 iOS 1차 검증(CI #91): 시뮬레이터에서 등록→`/p/act kl.open`→서버 연결 팝업(kidlink)이 그대로 그려짐 확인(screenshot-tab-community-set.png). 시험 인자: `-ccMode set` = 연결 팝업 자동 열기, `-ccMode board` = 허브 열기(연결된 자녀가 없으면 서버가 linked:0 을 줘서 곧바로 닫히는 게 정상). 허브 실화면·QR 연결은 자녀 앱과 짝지어 시험해야 함. 시작 크래시 교훈: ViewModifier 가 @EnvironmentObject 를 읽으면 `.environmentObject()` 보다 안쪽에 붙일 것.
- iOS 제약: 오버레이 불가 → Live Activity + 로컬 알림. 백그라운드 위치 "항상 허용"은 심사 사유서 필요.
- 엔진 워커 파일(engine/route-v2-worker.ascii.js)이 바뀌면 최신본을 전달하고 Cloudflare route-v2에 붙여넣기를 안내한다.

## 공유 코드 주의
- 키즈가 vendor로 가져가는 UI/Core 파일이 부모의 다른 폴더(Shared, Tabs)에 있는 타입을 쓰면 키즈 typecheck가 깨진다. 예: Color(argb:)는 Shared/Overlay.swift → 키즈에 KidsColor.swift로 복제, Core/Rules.swift는 vendor에서 제외. 공유 쪽에 새 의존을 넣을 때 키즈 typecheck도 확인할 것.
- SceneView: 장면 JSON이 화면보다 늦게 와도 적용되도록 onChange 새 값(j)을 쓴다. SceneDriver.diag()는 시험 실행 진단용.
- ios.yml은 concurrency(cancel-in-progress)로 겹친 빌드를 취소한다.

## 작업 방법 (이 세션에서 검증됨)
- git push는 프록시에서 막힘 → Chrome에서 GitHub 웹 업로드(`/upload/main/<dir>`)로 푸시. file_upload는 프로젝트 폴더나 스크래치패드 경로만 허용. 커밋 후 저장소 루트로 리다이렉트될 때까지 이동 금지.
- 빠른 검사: Actions "Scene typecheck"(~30초, Sources/Scene/** 푸시 시). 전체 빌드 "iOS build (simulator)"(~11–20분, 스크린샷은 ios-ci-out 브랜치).
- 오류 보기: 잡 페이지에서 실패 단계를 펼쳐 텍스트 읽기.
- 커밋 꼬리말: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>` + `Claude-Session: …`.

## 2026-11-27 (이어서) 좌우 밀기 · 고정 머리/꼬리 · 칩 먼저 켜기
- `Sources/UI/EngineSwipe.swift`: 안드로이드 SwipeCore + ScreenView mode 9 + ShellActivity.commSwipe 이식. 엔진이 화면에 담은 `sw{l,r,lh,rh,lc,rc,k,t}` 가 넘길 곳을 정하고(앱은 계산 없음), 창에 붙인 가로 팬 인식기가 몸짓을 알아본다(32pt 이상 또는 520pt/s 쓸기 · 고무줄 88pt · 나가기 0.11초 · 들어오기 56pt/0.34초 · 안 오면 450ms 뒤 제자리). 입력칸 · 가로로 밀리는 줄 · 시트 위에서 시작한 몸짓은 무시. `news_cat`(lc/rc) 먼저 켜기. 홈은 경로가 있고 탑승 중이 아닐 때만.
- 켜진 곳: 쇼핑 · 맛집 · 노선도 본문 · 소식 · 게시판 · 소통방 · 홈(경로 결과). 시험: `Tests/SwipeCoreTests.swift`.
- `ScreenBody`: 머리(head)는 위에 고정 · 꼬리(foot)는 아래에 고정 · 본문만 스크롤(전에는 머리가 같이 스크롤됐고 꼬리는 안 그려졌다).
- `Sources/UI/ChipPick.swift`: 칩(cat)을 누르거나 밀어서 칸을 넘기면 새 화면 전에 그 칩을 먼저 켠다(안드로이드 pickChip/lightChip). 새 화면이 오면 거둔다. 경로 방식 탭(rh.tab.*) 먼저 켜기(pickRtab)는 아직.
- 서버는 건드리지 않았다(사용자 지시 "서버는 최신이니까 건들지마").
- 경로 탐색 로딩 카드(rload): 경로를 찾는 동안 가운데 카드(엔진 /screen/dlg kind:rload — 뛰어가는 캐릭터)를 띄우고 결과가 그려지면 닫는다(`HomeModel.rload`). 처음 한 번은 미리 받아 두고(prefetch), 못 받았으면 그때는 카드 없이.
- 하차 7분 전 추천 시험(설정 > 하차 7분 전 추천 > 시험 알림 · 상태 확인): `pgs` 에 `arr` 추가, `pg.arr` → 하위 시트(엔진 p=arr), `arr.t.<morning|lunch|night|shop>` → `RecoFlow.testBody` 로 /reco-text 를 받아 알림(앱이 앞이어도 팝업이 아니라 알림), `arr.stat` → 마지막 발송 단계 · 남은 시간(RideLoop.recoInfo) 표시.
- 아래로 당겨 새로고침: 맛집 · 노선도(버스) 본문(`ScreenBody(onPull:)` → `.refreshable`). 안드로이드는 스프링 모양이지만 iOS 표준 당기기를 쓴다.
- 설정 화면은 '알림·편의 기능' 메뉴 모양이 아니라 예전 긴 화면 모양이다: 엔진이 notif+conv 가 pgs 에 있어야 메뉴 모양으로 그리는데, conv 팝업에 위젯 · 다른 앱 위에 표시 · 백그라운드 유지(안드로이드 전용) 줄이 고정으로 들어 있어 iOS 에서는 동작 없는 줄이 생긴다. 서버를 바꾸지 말라는 지시라 이대로 둔다(서버가 pgs 로 conv 줄을 걸러 주게 되면 메뉴 모양으로).

- 떠 있는 단추(fab): 화면의 `fab{s,icon,act}` 를 본문 아래 가운데에 금색 알약으로 그린다(게시판 '제보 글쓰기'; `ScreenBody` 의 `Fab`/`FabButton`). 안내창(DlgCard) 바깥을 누르면 엔진이 정한 `tap` 행동을 보낸다(없으면 dl.close).
- 서버 지연 안내: 엔진이 HTTP 503 + `delayed:true,retry:[초…]` 화면을 주면 `Net.screen` 이 오류가 아니라 그릴 화면으로 돌려주고(쇼핑), `AutoRetry` 가 그 간격(1~120초, 6번까지)마다 뒤에서 다시 받는다. 단추 `gdm_retry` 는 `Host.handle` 이 받아 `reloadTick` 을 올린다(600ms 안 거듭 누름은 한 번). 통신 자체가 안 돼 탭이 비면 `RetryCard`(안드로이드 ShellCore.errorScreen 과 같은 문구 · 단추, 4·8·16·30초 자동 재시도). 시험: `Tests/RetryTests.swift`.
- 경로 방식 탭(rh.tab.*)·두 칸 단추(btog)도 누르면 새 화면 전에 먼저 켠다(`ButtonNode`, `ChipPick.pickBtn` — 켜진 단추와 모양을 맞바꾸고 0.15초 섞는다; 밀어서 넘길 때도 `light`). 새 화면 판별은 `ChipPick.sig`(탭 · 칩 켜짐 모양)이 바뀔 때 거둔다. 시험: `Tests/ChipPickTests.swift`.
- 정류장 이름 설정(AliasCard)은 이미 있었고 글꼴 13 · 단추 높이 44 · 너비 340 으로 안드로이드와 맞췄다.
- 하단 토스트: 안드로이드는 `toast()` 본문을 비워 아무것도 안 뜬다 → iOS 도 `Host.say` 가 화면에 띄우지 않고 로그만 남긴다(`Host.toastOn` 으로 되돌림).
- 탭을 옮기면 새 화면이 흐림 0.35 → 1 로 240ms 떠오른다(`TabFadeIn`, 소통방 제외 — 안드로이드 fadeIn).
- 입력줄 둥근 아이콘 단추(`inbar.bicon` — 소통방 · 홈 실시간 대화 보내기): 금색 동그라미(지름 bh) + 흰 아이콘 17pt (`InbarNode`).
- 안내창(DlgCard): `fit`(가장 긴 글 줄에 맞춰 너비를 줄임) · `line`(카드 테두리 1pt — 엔진이 줄 때만).
- 흐르는 이름(`text`/`bar` 의 `mq`+`rw`): 지도 역 카드 이름 · 시간표 제목이 오른쪽에 놀이터 칸(rw)을 남기고 한 줄로 흐른다 — 멈춤 1.2초 · 초당 30pt · 끝에서 1.2초 멈췄다 되돌아옴(`Marquee.swift`).
- 지도 2초 꾹 누르기(`tmap.hold:'mp.lp'` · `hms`): 버스 '내 주변' 지도를 움직이지 않고 2초 누르면 `mp.lp.<위도>_<경도>` 를 보내고(`TmapNode.holdBegin`), `MapModel.busPin` 이 정류장 요청의 `bus.pin:[위도,경도]` 로 실어 엔진이 그 주변 100m 정류장을 찾는다. 📍 · 새로고침(`mp.loc/rf/rt`)은 핀을 버린다.
- 안드로이드가 읽는데 iOS 가 아직 안 읽는 화면 값(2026-11-27 점검): (`an` 은 RowAnim 으로 옮김 — 아래 '버튼 줄 전환'), `anchor`(소통방 아래 붙임; ChatTab 이 따로 처리), `fit/fmin/fmax/frh/fo`(엔진이 안 보냄), `ffill/fd/fk`(안 보냄), `grp`(안 보냄), `ix`(뉴스 순번 보조), `lp`(3초 꾹 — 키즈 장소 등록).
- 화면 기억 · 뼈대: `Sources/UI/ScreenCache.swift` — 받은 엔진 화면을 메모리 + 기기 캐시 폴더(7일)에 담아 두었다가 쇼핑 · 소식은 탭을 열 때 옛 화면을 먼저 보이고 새로 받으면 바꾼다(안드로이드 cachePut/showCached). 첫 화면이 오기 전에는 빙글빙글 대신 뼈대(`SkelScreen`: 홈·쇼핑 cards · 노선도 map · 맛집/소식/게시판 list — 안드로이드 skeletonScreen). 게시판(`board`) · 소통방(`chat|방`) · 맛집(`food|동네칸` 약 1km, '전체' 칩만)도 같은 식으로 옛 화면을 먼저 보인다(맛집은 원자료가 다시 올 때까지 '불러오는 중' 화면으로 안 갈아끼움: FoodModel.held). 홈 · 노선도는 눌림이 앞서 받은 상태에 기대서 아직 기억하지 않는다(안드로이드 restoreState 에 해당하는 일이 먼저 필요).

## 탭 옮기기 · 다시 누르기 (안드로이드 showTab / tabSettle / Debounce.TAP_MS)
- 탭을 옮기면 새 화면이 흐림 0.85 → 1, 아래 4pt → 제자리, 180ms, 곡선 (0.32, 0.72, 0, 1) 로 떠오른다(`TabFadeIn`). 소통방도 같다. 예전 0.35 → 1 은 안드로이드 fadeIn(새 화면이 캐시 없이 올 때)이라 탭 이동과는 다른 것.
- 이미 켜진 탭을 다시 누르면 안드로이드는 showTab 을 다시 돌아 그 탭을 새로 받고 다시 떠오른다 → `Host.call("tab.x")` 가 같은 탭이면 `reloadTick`·`settleTick` 을 올린다.
- 같은 탭 버튼 350ms 안의 거듭 누름은 한 번으로(`TapGate`, 시험 `TapGateTests`).
- 안드로이드의 TAB_GAP_MS(120ms 새로 받기 미루기)는 iOS 에서는 탭을 옮기면 화면이 새로 올라오고 앞 화면의 통신 작업이 취소되므로 따로 두지 않는다.
- 쇼핑 '최근에 보여 준 상품'(ShopRecent)은 이미 `RecoFlow.recentNames/recentAdd/inject` 로 들어 있다(추천 요청에 `shopRecent` 를 싣고, 답의 `shopItem.n` 을 기억).

## 캐릭터 놀이터 (안드로이드 PlayCore.java / PlayView.java)
- 지도 역 팝업의 이름(`text` mq+rw) 오른쪽, 시간표 머리줄(`bar` mq+rw) 제목 오른쪽 빈 칸에서 동물 2~3마리가 논다. 배경 8가지(낮·노을·풀밭·사탕·눈·바다·밤·오로라) 중 하나, 캐릭터별 놀이(강아지 킁킁·응가 / 고양이 나무타기·훌쩍 / 두더지 땅속·삽질 / 올챙이 웅덩이 / 독수리 날기).
- 계산: `Sources/Core/PlayCore.swift`(순수 · 시험 `PlayCoreTests`), 그림: `Sources/UI/PlayView.swift`(`PlayField` = TimelineView 30fps + Canvas 두 겹: 배경은 좌우 20%·위 50% 지우개 mask, 캐릭터는 지우지 않음). 자리는 `MarqueeLabel` 안에서 `PlayCore.popupHost/ttHost` 로 정한다(이름이 길어 90pt 칸이 안 나오면 놀이터 없음).
- 캐릭터 시트는 `RunnerArt`(경로 로딩 캐릭터와 같은 시트)를 쓰고, 16칸을 그릴 크기(화소 3배)로 한 번만 줄여 둔다(`PlaySim.cut`). 시트가 아직 안 읽혔으면 배경만 먼저 논다.
- 팝업 → 시간표: `PlayHub.snap` 에 팝업이 0.5초마다·사라질 때 장면을 적어 두고, 시간표가 그대로 이어받는다(칸 크기가 달라도 위치는 비율).
- 모션 줄이기(손쉬운 사용)가 켜져 있으면 움직이지 않고 첫 장면만 그린다(안드로이드 ANIMATOR_DURATION_SCALE==0 과 같다). 다크는 앱 테마(`theme`) 를 따른다.
- 안드로이드와 다른 점: 놀이터 칸은 이름 노드 안에 겹쳐 그린다(안드로이드는 시트 위에 따로 얹은 View). 아래 줄(노선 알약)과 겹치는 4pt 는 알약 아래로 깔린다.

## 버튼 줄 전환 연출 (안드로이드 ActRowCore / ScreenView.drawRowAnim)
- row 노드의 `an:{k, ms, sq, bg, e:[x1,y1,x2,y2], o:{s, fill, tc}}` — 칸이 셋(모두 button)일 때만. k = push_in · push_out · slide_down · slide_up. `Sources/UI/RowAnim.swift`: `ActRowCore`(수식 · 시험 `RowAnimTests`) + `RowNode`(줄) + `RowAnimOverlay`(최종 모양 위에 가리개 색 `bg` 를 깔고 네 조각 A·B·C·O 를 움직인다. 눌림은 아래 단추가 받는다).
- `sq`(엔진 시계)가 방금(2.5초 안)일 때만 그린다 — 옛 전환은 최종 모양만. 시작 시각은 `sq` 에서 이미 지난 만큼 앞당긴다(안드로이드와 같다). 옛 칸 O 는 셋째 단추 모양에 `o.s`·`o.fill`·`o.tc` 만 바꾼다.

## 내 위치 공유 GIF (안드로이드 ShareAnim / ShareArt.gif / GifEnc)
- 마커를 뺀 카드 그림(`ShareCardView.hideMarker`) 위에서 마커가 깜박이고(물결 · 점), 친구 한 마리(무작위)가 노선선 위를 오간다. 98프레임 · 프레임당 0.07초 · 반복. 계획 `Sources/Core/ShareAnim.swift`(시험 `ShareAnimTests`), 그리기·GIF 쓰기 `Sources/Ride/ShareGif.swift`(ImageIO). 못 만들면 정지 그림으로 보낸다.
- 공유창에는 글 + GIF 파일(임시 폴더 `gildongmu_<ts>.gif`)을 실어 보낸다. 마커 자리는 `ShareCardView.markerPos`.

## 화면 기억 · 떠오름 · 팝업 높이 (2026-11-28)
- 맨 위 문구(`hdr`)와 아래 탭 막대(`tabs|탭`)도 `ScreenCache` 에 담아 옛 화면을 먼저 보인다(`RemoteScreenInline.cacheKey`). 탭 막대는 앱을 켜면 다른 탭 것도 미리 받아 두고(`RootView.prefetchTabBars`, 안드로이드 prefetchTabs), 이번 실행에서 10분 안에 받은 것은 다시 안 받는다(`ScreenCache.fresh`). 맨 위 문구는 켤 때 · 10분마다만 받는다(전에는 화면이 다시 그려질 때마다 받았다).
- 뼈대 → 진짜 화면이 처음 올라올 때 흐림 0.35 → 1, 240ms(`Sources/UI/ArrivalFade.swift` — `.transition(.arrival)` + `.arrivalFade(화면 있나)`; 홈 · 쇼핑 · 소식 · 게시판 · 맛집 · 노선도). 옛 화면을 먼저 보인 경우와 소통방은 안 쓴다(안드로이드 fadeIn 과 같다).
- 팝업처럼 내용 높이로 줄어드는 자리에서는 `ScreenBody(eager: true)`(게으른 쌓기가 높이를 못 재서 납작해진다). 시간표 팝업은 화면 62% 높이로 고정하고 목록이 그 안을 채운다(전에는 첫 줄만 보이고 잘렸다 — CI 캡처 screenshot-map-tt-1.png 로 발견).
- 노선도(`maph|모드|지역|칩` · `mapb|모드|지역|칩[|주변/즐겨찾기|위치칸 0.001°≈110m]`)도 옛 화면을 먼저 보인다(`MapModel.useCache`). 방식 · 지역 · 칩 · 주변/즐겨찾기를 바꿀 때도 본 적 있는 칸이면 먼저 올린다. 버스 본문은 받은 지 10분 안일 때만(안드로이드 BUS_FRESH_MS), 정류장을 골라 펼친 화면 · 덜 받은 화면(info.bus.need 남음)은 안 담는다. 캐시 화면을 올릴 때 `readInfo` 도 다시 돌려 눌림 번호표(stops · rts · rs)를 맞춘다.
- 커뮤니티 칩 줄(`cchips|방식`)과 설정(`settings|<저장값 지문>` — 안드로이드 settingsKey 와 같은 생각: facts 가 같을 때만 기억한 화면을 보인다)도 옛 화면을 먼저, 설정은 뼈대(list) · 떠오름까지.
- 주의: `SwipeArea` 는 `Color.clear` 위에 내용을 얹는 틀이라 스스로 높이가 없다 → `fixedSize(vertical:)` 로 내용 높이에 맞추는 팝업에서 `ScreenBody` 를 그대로 쓰면 납작해진다. 팝업은 `ScreenBody(eager: true)`(SwipeArea 를 거치지 않음) 또는 DlgCard 처럼 직접 쌓는다. 시험 인자 `-mapStn 강남 [-mapTt 1]` 로 CI 가 역 팝업 · 시간표 캡처를 남긴다(screenshot-map-stn-1/2 · map-tt-1) — 놀이터(캐릭터) 장면도 거기서 확인.
- 홈: 켠 직후 빈 홈(입력 없음 · 경로 없음 · 안내 아님)이면 마지막으로 받은 빈 홈(`home|idle`)을 먼저 보이고 새로 받으면 바꾼다(`HomeModel.idle`). 경로가 있거나 글자를 넣은 홈은 눌림이 그 상태에 기대므로 기억하지 않는다(안드로이드 restoreState 에 해당하는 일이 있어야 함).
- 켠 뒤 4초 지나 아직 안 본 탭의 화면(쇼핑 · 소식 · 게시판)을 미리 받아 `ScreenCache` 에 둔다(`RootView.prefetchScreens`, 안드로이드 prefetchTabs). 맛집은 위치가 필요해서, 소통방은 롱폴이라 제외.

## 시트 움직임 · 라이브 액티비티 경고 · 캐릭터 시계 위젯 (s483)
- `Sources/UI/SheetMotion.swift` — `View.sheetIn()`: 안드로이드 slideIn(투명 0→1 · 아래 56pt→0 · 340ms · 곡선 0.32,0.72,0,1, 닫을 땐 즉시). 모든 시트 패널(Settings sub · Board 글쓰기 · News 상세 · Fav · Home 상세 · Map 경로 · 역 팝업)에 씀. 역 팝업→시간표 높이는 `.animation(timingCurve(0.32,0.72,0,1,0.3), value: m.ttMode)`.
- 라이브 액티비티(`Widget/RideLive.swift`): 경고 단계(alert 1·2)에 잠금화면 카드 둘레 무지개 테두리(`RainbowRing`, 90조각, 안드로이드 RideOverlay.Border 와 같은 색·꼬리 식 — `OvRing` in `Shared/Overlay.swift`). iOS 라이브 액티비티는 계속 돌 수 없어서 갱신 시각(`at`)에 맞춰 빛의 머리 자리가 옮겨 간다. 섬 테두리색(keylineTint)도 같은 색.
  진동: `LiveRide.vibrate` — alert>0 && alertVibe && 새 alertAt(20초 안)일 때 `SceneHaptics` "alert1"(300/100/300/100/300) · "alert2"(400/150/400). 앱이 앞에 있을 때만 울리고, 뒤에서는 `AlertConfiguration` 소리/진동이 대신한다. OvState 에 `alertAt` 추가.
- 캐릭터 시계 위젯(홈 화면, `Widget/ClockWidget.swift` + `Shared/Gw*.swift`):
  - `GwRandom`(JRandom: 자바 Random 과 같은 수열 — 같은 씨앗이면 안드로이드와 같은 걸음) · `GwGeo`(WidgetGeo 포팅) · `GwSim`(WidgetSim 포팅: 걷기·콩콩·시계 위 오르기·매달리기·응가·잠자리·인사·술래잡기 등 26가지 동작) · `GwArt`(WidgetArt 포팅 → `GwDraw` 목록) · `GwCard`(날짜 → 시계 → 캐릭터 층, SwiftUI) · `GwPlan.episode`(깨어남→돌아다님→잠자리→숨쉬며 잠을 시각표로 펼침).
  - 위젯은 값만 든 `GwDraw` 목록을 타임라인 항목으로 갖고(그림은 `GwSheets` 가 시트를 칸마다 160px 로 줄여 캐시 — 위젯 메모리 한도 때문), 15분치를 한 번에 만든다(5분마다 한 번 깨어 100초 돌아다님, 2.5초 간격 장면). 잠든 동안엔 분이 바뀔 때마다 시계 글자만 갱신.
  - 종류: `gdm.clock.black`(검은 글씨 · 밝은 배경) · `gdm.clock.white`(흰 글씨 · 어두운 배경). 작은 위젯 = 세로형, 중간 = 가로형.
  - ★ iOS 한계: 100ms 프레임 불가(타임라인 2~3초) · 투명 배경 불가(iOS 16) · 위젯 안 버튼은 iOS 17+ AppIntent 만 · 앱 설정(출퇴근 시각 등)을 위젯이 읽으려면 App Group 이 필요한데 무료 Apple ID 사이드로드에서는 불확실 → **출퇴근 응원 장면(말풍선 · [출근하기]/[퇴근하기])은 아직 없음.** 하려면 위젯 편집 화면(AppIntentConfiguration, iOS 17)으로 시각·요일을 받거나 App Group 이 되는지 먼저 확인해야 함. 엔진 `POST /commute-alarm {op:'wscene'}` 목록(WidgetSceneCore.java)·`/widget-say` 는 위젯이 직접 받아도 된다(서버는 건드리지 않는다).
  - 시험: `Tests/GwSimTests.swift`(자바 난수 일치 · 위젯 안에 머묾 · 잠자리 · 에피소드 길이) + 앱을 `-gwPreview` 로 켜면 위젯 장면을 화면에 띄워 CI 가 `screenshot-gw-preview.png` 를 남긴다.
- 위젯·라이브 액티비티 열기: `gildongmu://tab/<탭>` (project.yml URL 스킴 `gildongmu` 추가, RootView `.onOpenURL`).

## 앱 탑승 시트 · 안내창 움직임 · 역 팝업 끌기 (s484)
- `Sources/UI/RsSheet.swift` — 안드로이드 RsSheetView·RsCore 포팅. 엔진 overlay.rs(`OvState.rsSt/rsBt/rsK/rsKick/rsNm/rsChip/rsCbg/rsCfg/rsMode/rsBar`, `rsShown`)를 그린다.
  올라온 시트(board, 높이 83) = RootView VStack 맨 아래 칸(탭 막대와 본문이 함께 밀림, 0.46초 곡선 0.22,1,0.36,1) · 대기 알약(wait)·되돌리기 캡슐(undo) = 본문 ZStack 아래쪽 14pt 위에 뜸. 행동은 `RideLoop.act("press|undo|pill|open|close")`. 시트를 아래로 36pt+ 쓸면 close, 알약을 위로 28pt+ 쓸면 open, 탭 막대 쓸기(`RsCore.tabSwipe`)도 연결. 시험: `-demoRs rsboard|rswait|rsundo`(CI 화면 `screenshot-rs-*.png`).
  미구현: 시트가 닫히며 오른쪽 아래 알약으로 줄어드는 연출(안드로이드 toWait), 대기 알약 높이 변화 시 sibling 연동.
- 안내창(DlgCard) 열림: 바탕 페이드 + 카드 0.9→1 + 투명 0→1(150ms). 위치 안내(`host.locd`)는 slidePop — 위에서 -34pt→0(440ms, 0.22,1,0.36,1), 바탕 0.68, 닫힐 땐 아래 30pt + 흐림 240ms.
- 역 팝업 끌기(MapTab `stnDrag`): 위로 끌면 팝업이 손가락을 따라 자라고(28pt↑ 또는 빠르게 놓으면 `openTimetable`), 아래로 끌면 따라 내려가다 40pt↑/빠르게 놓으면 닫힘(160~240ms, 0.4,0,0.2,1), 아니면 180ms 되돌림. **시간표(ttMode)에서의 아래로 끌어 닫기는 아직 없음**(목록 스크롤과 충돌 — 스크롤 맨 위일 때만 해야 해서 별도 작업).
- 노선도 역 누름: 팝업(276pt)에 가려질 자리면 380ms 가운데로(`ensureVisible`).

## 탑승 안내 이어가기 · 종료 시한 · 즉시 반응 · 위젯 메모리 (s485, 버그 점검)
- **행동은 바로 먹는다**: `RideLoop.act/press/recoDone` 이 `wake()` — 안내 루프의 쉬는 시간(`nap`, 0.2초 간격으로 깨어 봄)을 끊고 곧바로 한 걸음(안드로이드 ovHost.act 의 `removeCallbacks+post`). 전에는 [탑승]·되돌리기·알약이 최대 5~8초 뒤에야 먹었다.
- **앱이 꺼졌다 켜져도 안내가 이어진다**(안드로이드 `RideService.save` · `RideCore.restore` · `HomeCore.rideSnapshot/restoreRide` · `restoreRideCard`):
  `RideLoop` 이 걸음마다 `{state,text,at}` 을 UserDefaults `ride.saved` 에, `HomeModel.saveSnap()` 이 확정한 경로 카드 `{raw,tab,a,b,bt,rb,dl,me}` 를 `ride.snap` 에 적는다. 앱을 켤 때 `RootView.onAppear → HomeModel.restoreRideIfAny()` 가 두 가지가 다 있고 마지막 갱신이 30분 안(`MAX_AGE_MS`)이며 도착 예정+10분 안일 때만 경로 카드와 루프를 되살린다. 끝나면(도착 done · 시한 · 사용자 종료) `RideLoop.stop()` 이 저장본을 지운다.
  ★ iOS 는 안드로이드 포그라운드 서비스와 달리 위치 권한 "사용 중" 에서는 죽은 앱이 저절로 되살아나지 않는다 — 사용자가 다시 켰을 때 이어 주는 것까지가 한계.
- **종료 시한**(안드로이드 `RideCore.deadlineMs` · `END_GRACE_MS`): 엔진 state.stops 의 마지막 정류장 도착 예정(fin) + 10분이 지나면 루프가 스스로 `stop()`(안 끝난 안내가 GPS 를 계속 쓰지 않게). `RideLoop.deadline(_:)`.
- 라이브 액티비티: 앱이 재시작되면 남아 있는 것을 `adopt()` 로 이어 쓰고(둘 이상이면 나머지 종료), `end()` 는 `Activity.activities` 전부를 끝낸다. 경고 진동은 라이브 액티비티를 꺼 둬도 울린다.
- 위젯 메모리: `GwSheets` 캐시를 시트 14장(칸 128px ≈ 14MB)까지만 두고 오래 안 쓴 것부터 내보낸다(15분치 장면에서 캐릭터 3마리씩 × 3번 × 시트 4~5장이 쌓여 약 30MB 한도를 넘을 수 있었다).
- 시험: `Tests/RideSaveTests.swift`(시한 계산 · 저장본 30분/시한 판정 · 깨진 저장본).
- 안드로이드에는 있지만 iOS 에는 없는 것(의도): `/screen/batch` 묶음 요청(시작 최적화 — iOS 는 탭별로 받음), 채팅 방 배경 순회 미리받기(chatBg), 오버레이 전용 `dismissedRsKey/AlertAt`(오버레이가 없으므로).

## 설정 화면 메뉴 모드 · 알림/편의 기능 팝업 (s486)
- `SettingsModel.facts()` 의 `pgs` 에 `notif`·`conv` 를 실어 엔진(`settings.js`)이 안드로이드와 같은 **menu 모드**로 첫 화면을 그린다(커뮤니티 아이디 → 출퇴근 브리핑 → 테마 → '알림 · 편의 기능'(줄 둘) → 길동무 패밀리 → 약관). 옛 긴 화면(알림 스위치 · 하차 추천 · 위젯 · 오버레이 카드가 줄줄이)은 더 이상 안 쓴다.
- 줄을 누르면(`pg.notif` · `pg.conv`) 가운데 팝업 — `Host.menuPop`(RootView 가 `DlgCard` 로 그림: 너비 min(화면−44, 400) · r 20 · 바깥 흐림 0.68 · 바깥을 누르면 `pg.back`). 글 · 스위치는 엔진 `/screen/settings?p=notif|conv&f=<popFacts>` — 안드로이드 `ShellCore.popFacts` 와 같은 모양(`np · npd · ovl · gr · sup · sam · samw · ig · rl`). 같은 값이면 `ScreenCache` 로 바로 보이고 뒤에서 새로 받는다. `Sources/Tabs/SettingsPop.swift` = 팝업 사실 · 틀 · iOS 손질(`SetPop`).
- **iOS 에 맞춘 점**: ① `bg`(백그라운드 유지 = 배터리 최적화)는 iOS 에 없어서 줄을 뺀다. ② `ovl`('다른 앱 위에 표시') = **실시간 현황(Live Activity)** 켜기/끄기 — 글은 '잠금 화면 · 다이내믹 아일랜드에 표시'로 바꾸고 UserDefaults `ovl_ios_off` 에 저장(기본 켜짐, 안드로이드는 기본 꺼짐 + 첫 설치 안내). `LiveRide.apply` 가 이 값을 따르고, 끄면 떠 있는 활동을 바로 끝낸다. 켰는데 기기 설정에서 막혀 있으면 토스트 + 설정 앱 열기(안드로이드 PG_NEEDPERM). ③ `pg.gw`(캐릭터 시계 위젯)는 앱이 위젯을 대신 올릴 수 없어 아이폰 방식 안내 화면(`SetPop.gwGuide`: 홈 화면 길게 → + → 길동무 → 작은=세로 · 중간=가로)을 하위 시트로 보인다. '돌아다니는 시간'은 위젯이 앱 설정을 읽을 수 없어(App Group 불가) 뺐다.
- `pg.arr`(하차 7분 전 추천 시험) · `pg.gw` 는 팝업을 닫고 하위 시트를 연 뒤, 시트를 닫으면(`closeSub`) 그 팝업으로 돌아온다(안드로이드 setBack).
- 시험: `Tests/SettingsPopTests.swift`(엔진 conv 화면 실제 출력으로 bg 줄 제거 · ovl 문구 · 사실 JSON · 틀 값 · 스위치 기본/기억 · 위젯 안내).
- (s486 이어서) **안내창 층**: `RootView` 의 `reco · pop · cmPop · menuPop · locd · cmb` DlgCard 를 본문 ZStack 에서 `.overlay` 로 옮겨, 안드로이드 Dialog 처럼 맨 위 문구 · 아래 탭 막대까지 포함한 창 전체를 흐리게 덮고 창 가운데에 뜬다(탭 막대를 눌러도 팝업 뒤라 안 먹는다). 탭이 바뀌면 `menuPop · setSubOpen` 은 치운다.
- **설정 하위 화면**(하차 추천 시험 · 위젯 안내 · 약관 3종): 예전엔 설정 탭 안 아래 시트(위 둥근 20 + 아래 '닫기' 줄)였는데 안드로이드는 창 전체 Dialog + 맨 위 '‹ 설정' 단추(`pg.back`) 하나다. 이제 `Host.setSub/setSubOpen` 에 담고 `RootView` 가 `SetSubPage`(SettingsPop.swift)로 창 전체를 palette bg 로 덮어 그린다 — 열릴 때 아래 56 → 0 · 투명 0 → 1, 340ms 곡선 (0.32,0.72,0,1)(안드로이드 `slideIn`), 닫을 땐 바로. 왼쪽 가장자리 쓸기(70pt)도 `pg.back`. `SettingsModel.sub/subOpen` 은 host 로 넘기는 계산 속성.
- 시험 인자 `-ccMode set -setPop notif|conv|gw|arr`(CI 화면 `screenshot-set-*.png`). `-setPop` 이 있으면 `KidsHub.demoFromArgs` 의 연결 팝업은 열지 않는다.
