import Foundation

/// 앱 데이터(서재 DB, Claude 대화, 크롬 확장 사본)를 두는 Application Support 아래 폴더.
/// 시험 모드 앱("Quillo Test", bundle ID가 .test로 끝남)은 실제 서재와 섞이지 않게 따로 쓴다.
/// 설정(UserDefaults)은 bundle ID가 달라 macOS가 알아서 나눈다.
public enum AppData {
    public static var isTestBuild: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".test") == true }

    public static var folderName: String { isTestBuild ? "PaperLibrary-Test" : "PaperLibrary" }

    public static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }
}
