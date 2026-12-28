# 배포 계획

다른 사람이 내려받아 쓰게 하려면 무엇이 필요한지, 지금 어디까지 준비됐는지 정리한다.

## 방향 (2026-10-29)

- 포트폴리오 겸 **무료 배포**. 코드는 GitHub 공개 저장소에 올린다.
- v0.3.0까지는 **추가 비용 없이** ad-hoc 서명으로 냈다. 2026-12-29부터 Apple Developer Program(연 99달러)으로 Developer ID 서명과 공증을 받는다 (v0.3.1부터).
- 이름은 **Cheoma(처마)**. 처음 이름인 NotchBar는 이미 다른 프로젝트 여럿이 쓰고 있어서 바꿨다 (navtoj/NotchBar, azu/notchbar 등). 번들 ID는 `io.github.m-kim77.cheoma`.
- 라이선스는 GPL-3.0. 저장소는 `github.com/m-kim77/cheoma`이고, 첫 릴리스 전까지는 비공개로 둔다.
  - 2026-10-30 v0.1.0(베타)을 내면서 공개했다. 공개하기 전에 커밋 작성자 이메일을 GitHub noreply 주소(`69665461+m-kim77@users.noreply.github.com`)로 바꿨고 (GitHub 프로필에서도 이메일을 숨겨 두었다), 이 저장소의 `git config user.email`도 그 주소로 해 두었다.
- 베타 표시는 릴리스 제목과 README에만 붙인다 (2026-10-30). GitHub의 pre-release 표시를 쓰면 `releases/latest`가 그 릴리스를 건너뛰어 README의 내려받기 링크가 깨진다. 버전 번호는 0.x 그대로 간다.
- README는 영어(기본)와 한국어 두 가지로 유지한다 (2026-10-30). 앱 화면이 한국어뿐이라 다른 언어 README는 앱을 그 언어로 번역할 때 같이 만든다. 영어판은 한국어 UI 이름마다 번역을 달아 둔다.
- Homebrew는 내 tap(`m-kim77/homebrew-tap`)으로 낸다 (2026-12-29, v0.3.1부터). 아래 "Homebrew tap"에 정리했다.

## Developer ID 없이 배포하기 (v0.3.0까지)

드는 돈이 없는 것만 썼다.

| 할 일 | 쓰는 것 | 비용 |
|---|---|---|
| 코드 공개 | GitHub 공개 저장소 | 무료 |
| 앱 내려받기 | GitHub Releases에 zip 올리기 | 무료 |
| 자동 빌드 (선택) | GitHub Actions (공개 저장소는 macOS 빌드도 무료) | 무료 |
| 소개 페이지 (선택) | README, 또는 GitHub Pages(`아이디.github.io`) | 무료 |
| 서명 | ad-hoc 서명 (`SIGN_IDENTITY=-`) | 무료 |

Developer ID가 없어서 생기는 일과 대응:

- **처음 열 때 macOS가 막는다.** 인터넷에서 받은 서명 안 된 앱이라서다. macOS 15부터는 우클릭 › 열기로 넘어갈 수 없고, 시스템 설정 › 개인정보 보호 및 보안 › 맨 아래 "그래도 열기"를 눌러야 한다. README 설치 방법에 macOS 버전별로 적었다 (2026-10-30). 터미널을 쓰는 사람은 `xattr -dr com.apple.quarantine /Applications/<앱>.app`으로도 된다.
- **업데이트할 때마다 손쉬운 사용 권한을 다시 줘야 한다.** ad-hoc 서명은 빌드마다 서명이 달라져서 macOS가 다른 앱으로 본다. 시스템 설정에는 켜져 있는데 동작하지 않는 상태가 되므로, 앱이 이걸 알아채고 "목록에서 지우고 다시 허용" 방법을 안내해야 한다.
  - 무료로 피하는 방법은 자체 서명 인증서 하나로 매번 서명하는 것이다. 그러면 업데이트해도 권한이 유지된다 (처음 열 때 막히는 건 같다). 2026-10-29 개발용으로는 쓰지 않기로 했고, Developer ID를 쓰면서 배포용으로도 필요 없어졌다.
- **팬 도우미**: 지금 방식(관리자 암호로 설치)은 서명 없이도 된다. SMAppService 방식은 Developer ID가 있어야 해서, 가입 전까지는 지금 방식을 유지한다.
- **Homebrew**: 공식 저장소(homebrew/cask)는 서명·공증 안 된 앱을 받지 않는다. 내 tap(`아이디/homebrew-tap`)은 무료로 만들 수 있다.

## Developer ID로 배포하기 (v0.3.1부터)

**Developer ID**로 서명하고 Apple **공증**을 받는다. 처음 열 때 막히지 않고, 업데이트해도 손쉬운 사용 권한과 팬 도우미가 유지된다. 준비는 아래 "한 번만 하는 준비", 순서는 "릴리스 내는 법"에 있다.

v0.3.0 이하에서 올리는 사람은 서명이 바뀌므로 손쉬운 사용 권한과 팬 도우미를 한 번 다시 해야 한다. README의 "0.3.0 이하에서 올릴 때"에 적었다.

## 업데이트하면 권한을 다시 줘야 하나

macOS는 손쉬운 사용 권한을 줄 때 앱의 서명 정보도 같이 기억한다. 그래서 어떻게 서명하느냐에 따라 달라진다.

| 서명 | 다른 맥에서 처음 열 때 | 업데이트 후 권한 |
|---|---|---|
| ad-hoc (v0.3.0까지) | 막힌다. 시스템 설정 › 개인정보 보호 및 보안 › "그래도 열기"를 눌러야 한다 | 매번 다시 줘야 한다 |
| 자체 서명 인증서 | 막힌다 (위와 같음) | 같은 인증서로 서명하면 유지된다 |
| Developer ID + 공증 (v0.3.1부터) | 바로 열린다 | 같은 팀으로 서명하면 유지된다 |

Developer ID로 서명한 앱은 macOS가 "팀 ID + 번들 ID(`io.github.m-kim77.cheoma`)"로 알아본다. 같은 팀으로 서명한 새 버전은 같은 앱으로 취급하므로 권한이 그대로 남는다.

## App Store는 안 된다

App Store 앱은 샌드박스 안에서만 돌아야 하는데, Cheoma의 핵심 기능은 모두 샌드박스 밖에서만 된다. SMC(온도·팬), IOReport(구성요소별 전력), 다른 앱의 메뉴바 아이콘 누르기(손쉬운 사용), 관리자 권한 팬 도우미가 그렇다. 그래서 웹사이트나 GitHub에서 직접 배포한다.

## 지금 준비된 것

- `scripts/build-app.sh`에 `SIGN_IDENTITY`(Developer ID 인증서 이름)를 주면 그 인증서로 서명한다. `NOTARY_PROFILE`까지 주면 Apple 공증을 받고 배포용 `dist/Cheoma.zip`을 만든다.
- 개발 빌드도 배포판과 같은 hardened runtime으로 서명한다. 이 조건에서 센서(SMC, IOReport)가 동작하는 것을 확인했다 (2026-10-29). 손쉬운 사용과 팬 도우미는 권한을 다시 받은 뒤 확인한다.
- 팬 도우미는 설치할 때 버전을 적어 둔다. 업데이트로 도우미가 바뀌면 앱이 "다시 설치"를 안내한다.
- 개발 빌드도 키체인의 인증서로 자동 서명한다. Developer ID가 있으면 그것을, 없으면 Apple Development를 쓴다. 다시 빌드해도 손쉬운 사용 권한이 유지된다.
- README(영어·한국어): 설치(Homebrew · zip), 쓰는 법, 권한, 개인정보, 업데이트, 지우기, 문제 해결. 스크린샷은 `--render`로 만들어 `docs/images/`에 둔다.
- ad-hoc + hardened runtime 릴리스를 zip에서 풀어도 서명이 유효하고(`codesign --verify --deep --strict`) 센서가 동작하는 것(`--stats`)을 확인했다 (2026-10-30).

## 릴리스 내는 법

1. `Support/Info.plist`의 `CFBundleShortVersionString`(예: 0.3.2)과 `CFBundleVersion`(1씩)을 올리고, CHANGELOG의 Unreleased를 새 버전으로 바꿔 커밋한다.
2. 그 커밋에서 공증받은 zip을 만든다. zip 이름은 늘 `Cheoma.zip`이다. README의 내려받기 링크(`releases/latest/download/Cheoma.zip`)와 cask가 이 이름을 가리킨다.
   ```sh
   NOTARY_PROFILE=cheoma scripts/build-app.sh
   shasum -a 256 dist/Cheoma.zip
   ```
3. 태그를 달고 GitHub 릴리스에 zip을 올린다. 릴리스 노트에는 바뀐 점과 SHA-256을 적는다.
   ```sh
   git tag v0.3.2 && git push origin v0.3.2
   gh release create v0.3.2 dist/Cheoma.zip --title "Cheoma 0.3.2 (beta)" --notes-file <노트 파일>
   ```
4. tap의 버전과 해시를 올린다. 이걸 빼먹으면 brew 사용자는 업데이트를 받지 못한다.
   ```sh
   brew bump-cask-pr --write-only --commit --version 0.3.2 m-kim77/tap/cheoma
   git -C "$(brew --repository m-kim77/tap)" push
   ```

## Homebrew tap

저장소 `m-kim77/homebrew-tap`에 cask 파일 하나를 두면 `brew install --cask m-kim77/tap/cheoma`로 설치된다. 앱 파일은 GitHub Releases의 `Cheoma.zip`을 그대로 쓴다.

Homebrew 7.0.21에서 확인한 것 (2026-12-29):

- 전체 이름(`m-kim77/tap/cheoma`)으로 설치하면 그 cask만 신뢰 목록에 들어간다. `brew trust`를 따로 하지 않아도 되고, 업데이트와 지우기는 짧은 이름(`cheoma`)으로 된다.
- brew로 받은 앱에도 격리 표시가 붙고, 설치할 때 끄는 옵션은 없다. 공증이 없으면 brew로 설치해도 처음 열 때 막힌다.
- 업데이트할 때 brew는 서명한 사람이 같을 때만 "열어도 된다"는 허용을 새 버전에 이어 준다. ad-hoc 서명은 빌드마다 달라서 업데이트마다 다시 막히고, Developer ID는 이어진다.
- 팬 도우미는 `zap`(완전히 지우기)에서만 지운다. `uninstall`의 `launchctl`은 업데이트할 때도 돌아서, 거기에 넣으면 업데이트마다 도우미가 지워진다.
- 앱의 업데이트 확인은 릴리스 페이지를 열 뿐이라 `auto_updates`를 넣지 않는다.
- 공식 저장소(homebrew/cask)는 공증을 받은 앱만 받는다. 만든 사람이 직접 신청하면 별 225개, 포크 90개, watch 90개 중 하나도 채워야 한다.

## 한 번만 하는 준비 (Developer ID)

1. Apple Developer Program 가입: https://developer.apple.com/programs/ (연 99달러)
2. Developer ID Application 인증서 만들기: Xcode › Settings › Apple Accounts › 팀 선택 › Manage Certificates › `+` › Developer ID Application
3. 공증용 프로필 저장 (한 번만). Apple ID와 암호를 차례로 묻는다. 암호는 account.apple.com에서 만든 앱 암호를 넣는다.
   ```sh
   xcrun notarytool store-credentials cheoma --team-id <TEAMID>
   ```

무료 Apple ID로 받는 "Apple Development" 인증서는 내 맥에서 개발할 때만 쓸 수 있고, 다른 사람에게 배포하는 용도로는 쓸 수 없다. 릴리스는 Developer ID로 서명한다.

## 맥 종류별로 되는 것

| 맥 | 시스템 모니터 | 팬 조절 | 노치 |
|---|---|---|---|
| MacBook Pro (M 시리즈) | 됨 | 됨 (M5 Max에서 확인) | 실제 노치 |
| MacBook Air | 됨 | 팬이 없어서 없음 (팬 탭이 안 나온다) | 실제 노치 (M2 이후) |
| Mac Studio · Mac mini · iMac | 됨 | 팬이 있어서 될 것으로 보지만 아직 시험 못 함 | 노치가 없어서 화면 위 가운데에 가상 노치 |

- 팬 조절은 SMC 키(`F0md`/`F0Md`, `F0Tg`)로 한다. M1·M2는 수동 제어 전에 다른 키(`Ftst`)가 필요할 수 있어서 실제 기기에서 시험해야 한다. 안 되면 앱이 8초 안에 알아채고 자동으로 되돌린다.
- 인텔 맥은 대상이 아니다 (Apple Silicon 전용 빌드, 전력 측정 방식이 다름).

## 배포 전에 개발할 것

무료 배포에 필요한 것:

- ~~스크린샷~~ (2026-10-30 완료, `docs/images/`. `--render`로 만들고 아래 빈 곳을 잘랐다)
- ~~앱 아이콘~~ (2026-10-30 완료, `design/icon/`)
- 처음 실행 안내: 손쉬운 사용 권한이 왜 필요한지 설명하는 화면
- 권한이 풀렸을 때 안내: 업데이트 뒤 시스템 설정에는 켜져 있는데 동작하지 않는 경우를 알아채고 다시 허용하는 방법을 보여준다
- ~~업데이트 확인~~ (2026-11-01 완료, v0.2.0부터): GitHub `releases/latest`의 tag_name을 앱 버전과 숫자 단위로 비교해서, 새 버전이면 노치로 한 번 알리고 누르면 릴리스 페이지를 연다. 켜고 20초 뒤 한 번, 그 뒤로 하루에 한 번. 설정 › 업데이트에서 끈다. README의 개인정보 문구도 고쳤다.
  - 설치는 여전히 사용자가 새 zip을 받아 바꾼다. Sparkle로 내려받기·설치까지 하는 것은 공증(Developer ID)을 받은 뒤에 정한다: 공증 없이 Sparkle이 바꾼 앱은 다시 "그래도 열기"를 거쳐야 하고 손쉬운 사용 권한도 풀려서 얻는 게 적다.
- 릴리스 스크립트: 버전 올리기 → 빌드 → zip → sha256 출력

Developer ID를 쓰게 되면:

- 팬 도우미 설치를 SMAppService(macOS 13+) 방식으로 바꾸기. 관리자 셸 스크립트 대신 앱 안에 든 도우미를 등록하고, 사용자는 시스템 설정 › 일반 › 로그인 항목에서 허용한다. Apple이 권하는 방식이고 Developer ID 서명이 있어야 한다.
- ~~팬 도우미가 연결한 앱을 경로가 아니라 서명으로 확인하기~~ (2026-10-31, 도우미 v4: 설치할 때 앱의 지정 요구사항을 넘기고 메시지마다 확인한다). Developer ID로 서명하면 요구사항이 팀 ID 기준이 되어 업데이트해도 도우미를 다시 설치할 필요가 없다. 지금 ad-hoc 릴리스는 cdhash 기준이라 업데이트마다 다시 설치해야 한다.

공통:

- 다른 맥에서 테스트: 팬이 없는 MacBook Air, M1·M2(팬 제어 방식이 다를 수 있음), 노치 없는 맥, 외장 모니터
- 버전 번호: 배포할 때마다 `Support/Info.plist`의 `CFBundleShortVersionString`과 `CFBundleVersion`을 올린다
