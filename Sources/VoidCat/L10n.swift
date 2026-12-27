import Foundation
import VoidCatCore

/// In-app strings for Follow System + 12 languages. No .lproj bundles, so the
/// Settings picker can switch language immediately without relaunching.
enum L10nKey: String, CaseIterable {
    case openShelf
    case collapseShelf
    case swallowClipboard
    case hideCat
    case showCat
    case openStorage
    case settingsItem
    case clearVoid
    case about
    case githubHome
    case quit
    case hidden
    case aboutBody
    case ok
    case openGitHub
    case version
    case settingsTitle
    case appearanceLanguage
    case language
    case followSystem
    case dockEdge
    case leftSide
    case rightSide
    case behavior
    case autoCollapse
    case autoCollapseDetail
    case autoCatch
    case autoCatchDetail
    case sound
    case soundDetail
    case launchAtLogin
    case launchAtLoginDetail
    case storage
    case openStorageShort
    case catTooltip
    case dockLeft
    case dockRight
    case collapse
    case delete
    case copied
    case open
    case copyImage
    case recognizeText
    case copiedImage
    case copyText
    case copiedLink
    case unpin
    case pin
    case clearShort
    case clearHelp
    case empty
    case clipboardEmpty
    case launchAtLoginFailed
    case imageLoadFailed
    case noTextRecognized
    case screenshotPrefix
    case catStyle
    case catClassicBlack
    case catOrangeTabby
    case dragAllShort
    case dragAllHelp
    case quickLook
    case revealInFinder
    case compressJPEG
    case fileMissing
    case cleanMissing
    case movedToTop
    case dragSelectedShort
    case dragSelectedHelp
    case cancelSelectionShort
    case clearSelection
    case deleteSelected
}

enum L10n {
    static func resolved(_ language: VoidLanguage) -> VoidLanguage {
        language.resolved()
    }

    static func isRightToLeft(_ language: VoidLanguage) -> Bool {
        resolved(language) == .ar
    }

    static func brand(_ language: VoidLanguage) -> String {
        switch resolved(language) {
        case .zhHans: return "VoidCat 次元猫"
        case .zhHant: return "VoidCat 次元貓"
        default: return "VoidCat"
        }
    }

    static func t(_ key: L10nKey, language: VoidLanguage) -> String {
        let lang = resolved(language)
        if let value = tables[lang]?[key] { return value }
        return tables[.en]?[key] ?? key.rawValue
    }

    static func menuHeader(count: Int, hidden: Bool, language: VoidLanguage) -> String {
        let name = brand(language)
        let suffix = hidden ? " · " + t(.hidden, language: language) : ""
        let lang = resolved(language)
        switch lang {
        case .zhHans:
            return "\(name)（\(count) 项\(suffix)）"
        case .zhHant:
            return "\(name)（\(count) 項\(suffix)）"
        case .ja:
            return "\(name)（\(count) 件\(suffix)）"
        case .ko:
            return "\(name) (\(count)개\(suffix))"
        default:
            let noun = itemNoun(count: count, language: lang)
            return "\(name) (\(count) \(noun)\(suffix))"
        }
    }

    static func storedCount(_ count: Int, language: VoidLanguage) -> String {
        switch resolved(language) {
        case .zhHans: return "已存 \(count) 项"
        case .zhHant: return "已存 \(count) 項"
        case .ja: return "\(count) 件を保存中"
        case .ko: return "\(count)개 저장됨"
        case .es: return count == 1 ? "1 elemento guardado" : "\(count) elementos guardados"
        case .fr: return count == 1 ? "1 élément enregistré" : "\(count) éléments enregistrés"
        case .de: return count == 1 ? "1 Objekt gespeichert" : "\(count) Objekte gespeichert"
        case .pt: return count == 1 ? "1 item guardado" : "\(count) itens guardados"
        case .ru: return "Сохранено: \(count)"
        case .it: return count == 1 ? "1 elemento salvato" : "\(count) elementi salvati"
        case .ar: return "العناصر المحفوظة: \(count)"
        default: return count == 1 ? "1 item stored" : "\(count) items stored"
        }
    }

    static func copiedCharacters(_ count: Int, language: VoidLanguage) -> String {
        switch resolved(language) {
        case .zhHans: return "已复制 \(count) 字"
        case .zhHant: return "已拷貝 \(count) 字"
        case .ja: return "\(count) 文字をコピーしました"
        case .ko: return "\(count)자를 복사했습니다"
        case .es: return "Se copiaron \(count) caracteres"
        case .fr: return "\(count) caractères copiés"
        case .de: return "\(count) Zeichen kopiert"
        case .pt: return "\(count) caracteres copiados"
        case .ru: return "Скопировано символов: \(count)"
        case .it: return "Copiati \(count) caratteri"
        case .ar: return "تم نسخ \(count) حرفًا"
        default: return count == 1 ? "Copied 1 character" : "Copied \(count) characters"
        }
    }

    static func versionLine(version: String, build: String, language: VoidLanguage) -> String {
        "\(t(.version, language: language)) \(version) (\(build))"
    }

    static func compressedJPEG(old: String, new: String, language: VoidLanguage) -> String {
        switch resolved(language) {
        case .zhHans: return "已压缩 JPEG（\(old) → \(new)）"
        case .zhHant: return "已壓縮 JPEG（\(old) → \(new)）"
        case .ja: return "JPEG圧縮コピー済（\(old) → \(new)）"
        case .ko: return "JPEG 압축 복사됨 (\(old) → \(new))"
        case .es: return "JPEG copiado (\(old) → \(new))"
        case .fr: return "JPEG copié (\(old) → \(new))"
        case .de: return "JPEG kopiert (\(old) → \(new))"
        case .pt: return "JPEG copiado (\(old) → \(new))"
        case .ru: return "JPEG скопирован (\(old) → \(new))"
        case .it: return "JPEG copiato (\(old) → \(new))"
        case .ar: return "تم نسخ JPEG (\(old) ← \(new))"
        default: return "Copied JPEG (\(old) → \(new))"
        }
    }

    static func languagePickerTitle(_ language: VoidLanguage, uiLanguage: VoidLanguage) -> String {
        if language == .system { return t(.followSystem, language: uiLanguage) }
        return language.nativeName
    }

    private static func itemNoun(count: Int, language: VoidLanguage) -> String {
        let one = count == 1
        switch language {
        case .es: return one ? "elemento" : "elementos"
        case .fr: return one ? "élément" : "éléments"
        case .de: return one ? "Objekt" : "Objekte"
        case .pt: return one ? "item" : "itens"
        case .ru:
            let mod10 = count % 10
            let mod100 = count % 100
            if mod10 == 1 && mod100 != 11 { return "элемент" }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "элемента" }
            return "элементов"
        case .it: return one ? "elemento" : "elementi"
        case .ar:
            if count == 1 { return "عنصر" }
            if count == 2 { return "عنصران" }
            if (3...10).contains(count) { return "عناصر" }
            return "عنصرًا"
        default: return one ? "item" : "items"
        }
    }

    static let tables: [VoidLanguage: [L10nKey: String]] = [
        .zhHans: [
            .openShelf: "打开次元袋",
            .collapseShelf: "收起次元袋",
            .swallowClipboard: "吞入剪贴板",
            .hideCat: "暂时隐藏桌面小猫",
            .showCat: "显示桌面小猫",
            .openStorage: "在访达中打开存储目录",
            .settingsItem: "设置…",
            .clearVoid: "清空次元袋",
            .about: "关于 VoidCat",
            .githubHome: "GitHub 项目主页",
            .quit: "退出 VoidCat",
            .hidden: "已隐藏",
            .aboutBody: "贴在屏幕边缘的黑猫临时中转站。\n拖进去即吞入，点开吐出缩略图，随取随拖。",
            .ok: "好",
            .openGitHub: "打开 GitHub",
            .version: "版本",
            .settingsTitle: "VoidCat 设置",
            .appearanceLanguage: "外观与语言",
            .language: "语言",
            .followSystem: "跟随系统",
            .dockEdge: "停靠边缘",
            .leftSide: "左侧",
            .rightSide: "右侧",
            .behavior: "行为",
            .autoCollapse: "点外部 / 拖走后自动收起",
            .autoCollapseDetail: "关闭后，次元袋会一直展开，直到手动收起。",
            .autoCatch: "自动吞入新截图（桌面 + 剪贴板）",
            .autoCatchDetail: "默认关闭。打开后，新截图会自动进入次元袋。",
            .sound: "吞吐音效",
            .soundDetail: "吞入文件或吐出次元袋时播放轻音效。",
            .launchAtLogin: "开机自动启动",
            .launchAtLoginDetail: "登录 Mac 后自动启动 VoidCat。",
            .storage: "存储",
            .openStorageShort: "在访达中打开",
            .catTooltip: "点击吐出/收起 · 右键更多 · 按住可拖动，松手自动贴边",
            .dockLeft: "贴在左侧",
            .dockRight: "贴在右侧",
            .collapse: "收起",
            .delete: "删除",
            .copied: "已复制",
            .open: "打开",
            .copyImage: "拷贝图片",
            .recognizeText: "识别图片文字",
            .copiedImage: "已复制图片",
            .copyText: "拷贝文本",
            .copiedLink: "已复制链接",
            .unpin: "取消固定",
            .pin: "固定（拖走时不删除）",
            .clearShort: "清空",
            .clearHelp: "一键清空次元袋",
            .empty: "空",
            .clipboardEmpty: "剪贴板为空",
            .launchAtLoginFailed: "需从 Applications 运行以启用自启",
            .imageLoadFailed: "无法读取图片",
            .noTextRecognized: "未识别到文字",
            .screenshotPrefix: "截图",
            .catStyle: "猫咪风格",
            .catClassicBlack: "经典黑猫",
            .catOrangeTabby: "暖橘条纹猫",
            .dragAllShort: "拖出全部",
            .dragAllHelp: "按住拖出次元袋里的全部内容",
            .quickLook: "快速预览",
            .revealInFinder: "在访达中显示",
            .compressJPEG: "压缩为 JPEG 并复制",
            .fileMissing: "原文件已移动或删除",
            .cleanMissing: "清理全部失效项",
            .movedToTop: "已在次元袋中，已置顶",
            .dragSelectedShort: "拖出已选",
            .dragSelectedHelp: "按住拖出已选中的内容",
            .cancelSelectionShort: "取消",
            .clearSelection: "取消选择",
            .deleteSelected: "删除已选",
        ],
        .zhHant: [
            .openShelf: "打開次元袋",
            .collapseShelf: "收起次元袋",
            .swallowClipboard: "吞入剪貼簿",
            .hideCat: "暫時隱藏桌面小貓",
            .showCat: "顯示桌面小貓",
            .openStorage: "在 Finder 中打開儲存目錄",
            .settingsItem: "設定…",
            .clearVoid: "清空次元袋",
            .about: "關於 VoidCat",
            .githubHome: "GitHub 專案首頁",
            .quit: "結束 VoidCat",
            .hidden: "已隱藏",
            .aboutBody: "貼在螢幕邊緣的黑貓臨時中轉站。\n拖進去即吞入，點開吐出縮圖，隨取隨拖。",
            .ok: "好",
            .openGitHub: "打開 GitHub",
            .version: "版本",
            .settingsTitle: "VoidCat 設定",
            .appearanceLanguage: "外觀與語言",
            .language: "語言",
            .followSystem: "跟隨系統",
            .dockEdge: "停靠邊緣",
            .leftSide: "左側",
            .rightSide: "右側",
            .behavior: "行為",
            .autoCollapse: "點外部 / 拖走後自動收起",
            .autoCollapseDetail: "關閉後，次元袋會一直展開，直到手動收起。",
            .autoCatch: "自動吞入新截圖（桌面 + 剪貼簿）",
            .autoCatchDetail: "預設關閉。打開後，新截圖會自動進入次元袋。",
            .sound: "吞吐音效",
            .soundDetail: "吞入檔案或吐出次元袋時播放輕音效。",
            .launchAtLogin: "登入時自動啟動",
            .launchAtLoginDetail: "登入 Mac 後自動啟動 VoidCat。",
            .storage: "儲存",
            .openStorageShort: "在 Finder 中打開",
            .catTooltip: "點擊吐出/收起 · 右鍵更多 · 按住可拖動，放手自動貼邊",
            .dockLeft: "貼在左側",
            .dockRight: "貼在右側",
            .collapse: "收起",
            .delete: "刪除",
            .copied: "已拷貝",
            .open: "打開",
            .copyImage: "拷貝圖片",
            .recognizeText: "辨識圖片文字",
            .copiedImage: "已拷貝圖片",
            .copyText: "拷貝文字",
            .copiedLink: "已拷貝連結",
            .unpin: "取消固定",
            .pin: "固定（拖走時不刪除）",
            .clearShort: "清空",
            .clearHelp: "一鍵清空次元袋",
            .empty: "空",
            .clipboardEmpty: "剪貼簿是空的",
            .launchAtLoginFailed: "需從「應用程式」執行才能啟用自動啟動",
            .imageLoadFailed: "無法讀取圖片",
            .noTextRecognized: "未辨識到文字",
            .screenshotPrefix: "截圖",
            .catStyle: "貓咪風格",
            .catClassicBlack: "經典黑貓",
            .catOrangeTabby: "暖橘條紋貓",
            .dragAllShort: "拖出全部",
            .dragAllHelp: "按住拖出次元袋裡的全部內容",
            .quickLook: "快速預覽",
            .revealInFinder: "在 Finder 中顯示",
            .compressJPEG: "壓縮為 JPEG 並拷貝",
            .fileMissing: "原檔案已移動或刪除",
            .cleanMissing: "清理全部失效項",
            .movedToTop: "已在次元袋中，已置頂",
            .dragSelectedShort: "拖出已選",
            .dragSelectedHelp: "按住拖出已選取的內容",
            .cancelSelectionShort: "取消",
            .clearSelection: "取消選取",
            .deleteSelected: "刪除已選",
        ],
        .en: [
            .openShelf: "Open Void Pocket",
            .collapseShelf: "Close Void Pocket",
            .swallowClipboard: "Swallow Clipboard",
            .hideCat: "Hide Desktop Cat",
            .showCat: "Show Desktop Cat",
            .openStorage: "Open Storage Folder in Finder",
            .settingsItem: "Settings…",
            .clearVoid: "Clear Void Pocket",
            .about: "About VoidCat",
            .githubHome: "GitHub Project Page",
            .quit: "Quit VoidCat",
            .hidden: "Hidden",
            .aboutBody: "A black cat perched on the edge of your screen, a temporary drop spot.\nDrag things in and it swallows them; click to spit out thumbnails you can grab and drag away.",
            .ok: "OK",
            .openGitHub: "Open GitHub",
            .version: "Version",
            .settingsTitle: "VoidCat Settings",
            .appearanceLanguage: "Appearance & Language",
            .language: "Language",
            .followSystem: "Follow System",
            .dockEdge: "Dock Edge",
            .leftSide: "Left",
            .rightSide: "Right",
            .behavior: "Behavior",
            .autoCollapse: "Auto-collapse after outside click or drag-out",
            .autoCollapseDetail: "When off, the pocket stays open until you close it yourself.",
            .autoCatch: "Auto-swallow new screenshots (Desktop + Clipboard)",
            .autoCatchDetail: "Off by default. When on, new screenshots go straight into the pocket.",
            .sound: "Swallow & spit sound effects",
            .soundDetail: "Play a soft sound when swallowing files or opening the pocket.",
            .launchAtLogin: "Launch at Login",
            .launchAtLoginDetail: "Start VoidCat automatically after you log in to your Mac.",
            .storage: "Storage",
            .openStorageShort: "Show in Finder",
            .catTooltip: "Click to spit out or tuck away · Right-click for more · Hold to drag, release to snap to the edge",
            .dockLeft: "Dock on Left",
            .dockRight: "Dock on Right",
            .collapse: "Close",
            .delete: "Delete",
            .copied: "Copied",
            .open: "Open",
            .copyImage: "Copy Image",
            .recognizeText: "Recognize Text in Image",
            .copiedImage: "Image copied",
            .copyText: "Copy Text",
            .copiedLink: "Link copied",
            .unpin: "Unpin",
            .pin: "Pin (keep when dragged out)",
            .clearShort: "Clear",
            .clearHelp: "Clear the void pocket",
            .empty: "Empty",
            .clipboardEmpty: "Clipboard is empty",
            .launchAtLoginFailed: "Run from Applications to enable launch at login",
            .imageLoadFailed: "Couldn’t read the image",
            .noTextRecognized: "No text recognized",
            .screenshotPrefix: "Screenshot",
            .catStyle: "Cat Style",
            .catClassicBlack: "Classic Black Cat",
            .catOrangeTabby: "Orange Tabby",
            .dragAllShort: "Drag All",
            .dragAllHelp: "Hold and drag out all stored items at once",
            .quickLook: "Quick Look",
            .revealInFinder: "Show in Finder",
            .compressJPEG: "Compress to JPEG & Copy",
            .fileMissing: "Original file moved or deleted",
            .cleanMissing: "Remove Missing Items",
            .movedToTop: "Already in pocket, moved to top",
            .dragSelectedShort: "Drag Selected",
            .dragSelectedHelp: "Drag to export selected items",
            .cancelSelectionShort: "Cancel",
            .clearSelection: "Clear Selection",
            .deleteSelected: "Delete Selected",
        ],
        .ja: [
            .openShelf: "次元袋を開く",
            .collapseShelf: "次元袋をしまう",
            .swallowClipboard: "クリップボードを飲み込む",
            .hideCat: "デスクトップの猫を一時的に隠す",
            .showCat: "デスクトップの猫を表示",
            .openStorage: "保存フォルダをFinderで開く",
            .settingsItem: "設定…",
            .clearVoid: "次元袋を空にする",
            .about: "VoidCat について",
            .githubHome: "GitHub プロジェクトページ",
            .quit: "VoidCat を終了",
            .hidden: "非表示",
            .aboutBody: "画面の端に張りつく黒猫の一時置き場。\nドラッグすると飲み込み、クリックするとサムネイルを吐き出すので、いつでも取り出してドラッグできます。",
            .ok: "OK",
            .openGitHub: "GitHub を開く",
            .version: "バージョン",
            .settingsTitle: "VoidCat 設定",
            .appearanceLanguage: "外観と言語",
            .language: "言語",
            .followSystem: "システムに合わせる",
            .dockEdge: "吸着する端",
            .leftSide: "左",
            .rightSide: "右",
            .behavior: "動作",
            .autoCollapse: "外側クリックやドラッグ後に自動でしまう",
            .autoCollapseDetail: "オフにすると、手動でしまうまで次元袋は開いたままになります。",
            .autoCatch: "新しいスクリーンショットを自動で飲み込む（デスクトップ + クリップボード）",
            .autoCatchDetail: "デフォルトはオフ。オンにすると、新しいスクリーンショットが自動で次元袋に入ります。",
            .sound: "飲み込み・吐き出しの効果音",
            .soundDetail: "ファイルを飲み込むときや次元袋を開くときに小さな効果音を鳴らします。",
            .launchAtLogin: "ログイン時に自動起動",
            .launchAtLoginDetail: "Mac にログインした後、VoidCat を自動で起動します。",
            .storage: "保存",
            .openStorageShort: "Finderで開く",
            .catTooltip: "クリックで吐き出す/しまう · 右クリックでその他 · 長押しで移動、離すと端に吸着",
            .dockLeft: "左側に貼りつく",
            .dockRight: "右側に貼りつく",
            .collapse: "しまう",
            .delete: "削除",
            .copied: "コピーしました",
            .open: "開く",
            .copyImage: "画像をコピー",
            .recognizeText: "画像の文字を認識",
            .copiedImage: "画像をコピーしました",
            .copyText: "テキストをコピー",
            .copiedLink: "リンクをコピーしました",
            .unpin: "固定を解除",
            .pin: "固定（ドラッグしても削除しない）",
            .clearShort: "空にする",
            .clearHelp: "次元袋をすべて空にする",
            .empty: "空",
            .clipboardEmpty: "クリップボードは空です",
            .launchAtLoginFailed: "自動起動を有効にするには「アプリケーション」から実行してください",
            .imageLoadFailed: "画像を読み込めませんでした",
            .noTextRecognized: "文字を認識できませんでした",
            .screenshotPrefix: "スクリーンショット",
            .catStyle: "猫のスタイル",
            .catClassicBlack: "クラシック黒猫",
            .catOrangeTabby: "茶トラ猫",
            .dragAllShort: "すべてドラッグ",
            .dragAllHelp: "長押しして保存中の項目をまとめてドラッグ",
            .quickLook: "クイックルック",
            .revealInFinder: "Finderで表示",
            .compressJPEG: "JPEG圧縮してコピー",
            .fileMissing: "元のファイルが移動または削除されました",
            .cleanMissing: "見つからない項目を削除",
            .movedToTop: "すでに保存済みのため先頭に移動しました",
            .dragSelectedShort: "選択をドラッグ",
            .dragSelectedHelp: "選択中の項目をまとめてドラッグ",
            .cancelSelectionShort: "キャンセル",
            .clearSelection: "選択を解除",
            .deleteSelected: "選択を削除",
        ],
        .ko: [
            .openShelf: "차원 주머니 열기",
            .collapseShelf: "차원 주머니 접기",
            .swallowClipboard: "클립보드 삼키기",
            .hideCat: "데스크톱 고양이 잠시 숨기기",
            .showCat: "데스크톱 고양이 표시",
            .openStorage: "Finder에서 저장 폴더 열기",
            .settingsItem: "설정…",
            .clearVoid: "차원 주머니 비우기",
            .about: "VoidCat 정보",
            .githubHome: "GitHub 프로젝트 페이지",
            .quit: "VoidCat 종료",
            .hidden: "숨김",
            .aboutBody: "화면 가장자리에 붙어 있는 검은 고양이의 임시 보관소.\n끌어다 놓으면 삼키고, 클릭하면 썸네일을 뱉어 내 언제든 꺼내 드래그할 수 있습니다.",
            .ok: "확인",
            .openGitHub: "GitHub 열기",
            .version: "버전",
            .settingsTitle: "VoidCat 설정",
            .appearanceLanguage: "모양 및 언어",
            .language: "언어",
            .followSystem: "시스템 설정 따르기",
            .dockEdge: "붙일 가장자리",
            .leftSide: "왼쪽",
            .rightSide: "오른쪽",
            .behavior: "동작",
            .autoCollapse: "바깥 클릭 또는 드래그 후 자동으로 접기",
            .autoCollapseDetail: "끄면 직접 접을 때까지 차원 주머니가 열린 채로 유지됩니다.",
            .autoCatch: "새 스크린샷 자동 삼키기(데스크톱 + 클립보드)",
            .autoCatchDetail: "기본값은 꺼짐입니다. 켜면 새 스크린샷이 자동으로 차원 주머니에 들어갑니다.",
            .sound: "삼키기·뱉기 효과음",
            .soundDetail: "파일을 삼키거나 차원 주머니를 열 때 작은 효과음을 재생합니다.",
            .launchAtLogin: "로그인 시 자동 실행",
            .launchAtLoginDetail: "Mac에 로그인한 뒤 VoidCat을 자동으로 실행합니다.",
            .storage: "저장",
            .openStorageShort: "Finder에서 열기",
            .catTooltip: "클릭하면 뱉기/접기 · 오른쪽 클릭하면 더보기 · 누른 채 드래그하고 놓으면 가장자리에 붙음",
            .dockLeft: "왼쪽에 붙이기",
            .dockRight: "오른쪽에 붙이기",
            .collapse: "접기",
            .delete: "삭제",
            .copied: "복사됨",
            .open: "열기",
            .copyImage: "이미지 복사",
            .recognizeText: "이미지 텍스트 인식",
            .copiedImage: "이미지를 복사했습니다",
            .copyText: "텍스트 복사",
            .copiedLink: "링크를 복사했습니다",
            .unpin: "고정 해제",
            .pin: "고정(드래그해도 삭제 안 함)",
            .clearShort: "비우기",
            .clearHelp: "차원 주머니 한 번에 비우기",
            .empty: "비어 있음",
            .clipboardEmpty: "클립보드가 비어 있습니다",
            .launchAtLoginFailed: "로그인 시 실행을 켜려면 응용 프로그램 폴더에서 실행하세요",
            .imageLoadFailed: "이미지를 읽을 수 없습니다",
            .noTextRecognized: "인식된 텍스트가 없습니다",
            .screenshotPrefix: "스크린샷",
            .catStyle: "고양이 스타일",
            .catClassicBlack: "클래식 검은 고양이",
            .catOrangeTabby: "치즈 태비 고양이",
            .dragAllShort: "모두 드래그",
            .dragAllHelp: "누른 채 저장된 모든 항목을 한 번에 드래그",
            .quickLook: "훑어보기",
            .revealInFinder: "Finder에서 보기",
            .compressJPEG: "JPEG로 압축 후 복사",
            .fileMissing: "원본 파일이 이동되거나 삭제됨",
            .cleanMissing: "유실된 항목 정리",
            .movedToTop: "이미 보관 중이라 맨 앞으로 이동됨",
            .dragSelectedShort: "선택 드래그",
            .dragSelectedHelp: "선택한 항목을 한 번에 드래그",
            .cancelSelectionShort: "취소",
            .clearSelection: "선택 해제",
            .deleteSelected: "선택 삭제",
        ],
        .es: [
            .openShelf: "Abrir la bolsa del vacío",
            .collapseShelf: "Cerrar la bolsa del vacío",
            .swallowClipboard: "Tragar el portapapeles",
            .hideCat: "Ocultar el gato del escritorio",
            .showCat: "Mostrar el gato del escritorio",
            .openStorage: "Abrir la carpeta de almacenamiento en el Finder",
            .settingsItem: "Ajustes…",
            .clearVoid: "Vaciar la bolsa del vacío",
            .about: "Acerca de VoidCat",
            .githubHome: "Página del proyecto en GitHub",
            .quit: "Salir de VoidCat",
            .hidden: "Oculto",
            .aboutBody: "Un gato negro pegado al borde de la pantalla, tu punto de paso temporal.\nArrastra cosas y las traga; haz clic para escupir miniaturas que puedes tomar y arrastrar.",
            .ok: "Aceptar",
            .openGitHub: "Abrir GitHub",
            .version: "Versión",
            .settingsTitle: "Ajustes de VoidCat",
            .appearanceLanguage: "Apariencia e idioma",
            .language: "Idioma",
            .followSystem: "Seguir el sistema",
            .dockEdge: "Borde de anclaje",
            .leftSide: "Izquierda",
            .rightSide: "Derecha",
            .behavior: "Comportamiento",
            .autoCollapse: "Cerrar automáticamente al hacer clic fuera o arrastrar fuera",
            .autoCollapseDetail: "Si está desactivado, la bolsa permanece abierta hasta que la cierres.",
            .autoCatch: "Tragar automáticamente las capturas nuevas (escritorio + portapapeles)",
            .autoCatchDetail: "Desactivado por defecto. Al activarlo, las capturas nuevas entran solas en la bolsa.",
            .sound: "Efectos de sonido al tragar y escupir",
            .soundDetail: "Reproduce un sonido suave al tragar archivos o abrir la bolsa.",
            .launchAtLogin: "Abrir al iniciar sesión",
            .launchAtLoginDetail: "Inicia VoidCat automáticamente al iniciar sesión en el Mac.",
            .storage: "Almacenamiento",
            .openStorageShort: "Mostrar en el Finder",
            .catTooltip: "Clic para escupir o guardar · Clic derecho para más · Mantén para arrastrar, suelta para pegar al borde",
            .dockLeft: "Pegar a la izquierda",
            .dockRight: "Pegar a la derecha",
            .collapse: "Cerrar",
            .delete: "Eliminar",
            .copied: "Copiado",
            .open: "Abrir",
            .copyImage: "Copiar imagen",
            .recognizeText: "Reconocer texto de la imagen",
            .copiedImage: "Imagen copiada",
            .copyText: "Copiar texto",
            .copiedLink: "Enlace copiado",
            .unpin: "Dejar de fijar",
            .pin: "Fijar (no se elimina al arrastrar)",
            .clearShort: "Vaciar",
            .clearHelp: "Vaciar la bolsa del vacío",
            .empty: "Vacío",
            .clipboardEmpty: "El portapapeles está vacío",
            .launchAtLoginFailed: "Ejecuta desde Aplicaciones para activar el inicio de sesión",
            .imageLoadFailed: "No se pudo leer la imagen",
            .noTextRecognized: "No se reconoció texto",
            .screenshotPrefix: "Captura",
            .catStyle: "Estilo del gato",
            .catClassicBlack: "Gato negro clásico",
            .catOrangeTabby: "Atigrado naranja",
            .dragAllShort: "Arrastrar todo",
            .dragAllHelp: "Mantén para arrastrar todos los elementos a la vez",
            .quickLook: "Vista rápida",
            .revealInFinder: "Mostrar en el Finder",
            .compressJPEG: "Comprimir a JPEG y copiar",
            .fileMissing: "El archivo original se movió o eliminó",
            .cleanMissing: "Limpiar elementos perdidos",
            .movedToTop: "Ya estaba guardado, movido al inicio",
            .dragSelectedShort: "Arrastrar sel.",
            .dragSelectedHelp: "Arrastra para exportar los elementos seleccionados",
            .cancelSelectionShort: "Cancelar",
            .clearSelection: "Quitar selección",
            .deleteSelected: "Eliminar sel.",
        ],
        .fr: [
            .openShelf: "Ouvrir la poche du vide",
            .collapseShelf: "Fermer la poche du vide",
            .swallowClipboard: "Avaler le presse-papiers",
            .hideCat: "Masquer le chat du bureau",
            .showCat: "Afficher le chat du bureau",
            .openStorage: "Ouvrir le dossier de stockage dans le Finder",
            .settingsItem: "Réglages…",
            .clearVoid: "Vider la poche du vide",
            .about: "À propos de VoidCat",
            .githubHome: "Page du projet GitHub",
            .quit: "Quitter VoidCat",
            .hidden: "Masqué",
            .aboutBody: "Un chat noir collé au bord de l’écran, votre point de passage temporaire.\nGlissez-y des éléments et il les avale ; cliquez pour recracher des vignettes à reprendre et à glisser.",
            .ok: "OK",
            .openGitHub: "Ouvrir GitHub",
            .version: "Version",
            .settingsTitle: "Réglages de VoidCat",
            .appearanceLanguage: "Apparence et langue",
            .language: "Langue",
            .followSystem: "Suivre le système",
            .dockEdge: "Bord d’ancrage",
            .leftSide: "Gauche",
            .rightSide: "Droite",
            .behavior: "Comportement",
            .autoCollapse: "Replier automatiquement après un clic extérieur ou un glisser-déposer",
            .autoCollapseDetail: "Désactivé, la poche reste ouverte jusqu’à ce que vous la fermiez.",
            .autoCatch: "Avaler automatiquement les nouvelles captures (bureau + presse-papiers)",
            .autoCatchDetail: "Désactivé par défaut. Activé, les nouvelles captures entrent directement dans la poche.",
            .sound: "Effets sonores d’avalement et de recrachage",
            .soundDetail: "Joue un son discret lors de l’avalement de fichiers ou de l’ouverture de la poche.",
            .launchAtLogin: "Ouvrir à l’ouverture de session",
            .launchAtLoginDetail: "Lance VoidCat automatiquement après l’ouverture de votre session Mac.",
            .storage: "Stockage",
            .openStorageShort: "Afficher dans le Finder",
            .catTooltip: "Clic pour recracher ou ranger · Clic droit pour plus · Maintenez pour déplacer, relâchez pour coller au bord",
            .dockLeft: "Coller à gauche",
            .dockRight: "Coller à droite",
            .collapse: "Fermer",
            .delete: "Supprimer",
            .copied: "Copié",
            .open: "Ouvrir",
            .copyImage: "Copier l’image",
            .recognizeText: "Reconnaître le texte de l’image",
            .copiedImage: "Image copiée",
            .copyText: "Copier le texte",
            .copiedLink: "Lien copié",
            .unpin: "Détacher",
            .pin: "Épingler (conservé si glissé dehors)",
            .clearShort: "Vider",
            .clearHelp: "Vider la poche du vide",
            .empty: "Vide",
            .clipboardEmpty: "Le presse-papiers est vide",
            .launchAtLoginFailed: "Lancez depuis Applications pour activer l’ouverture à la connexion",
            .imageLoadFailed: "Impossible de lire l’image",
            .noTextRecognized: "Aucun texte reconnu",
            .screenshotPrefix: "Capture",
            .catStyle: "Style du chat",
            .catClassicBlack: "Chat noir classique",
            .catOrangeTabby: "Roux tigré",
            .dragAllShort: "Tout glisser",
            .dragAllHelp: "Maintenez pour glisser tous les éléments en une fois",
            .quickLook: "Coup d’œil",
            .revealInFinder: "Afficher dans le Finder",
            .compressJPEG: "Compresser en JPEG et copier",
            .fileMissing: "Fichier d’origine déplacé ou supprimé",
            .cleanMissing: "Supprimer les éléments manquants",
            .movedToTop: "Déjà dans la poche, placé en tête",
            .dragSelectedShort: "Glisser sél.",
            .dragSelectedHelp: "Glissez pour exporter les éléments sélectionnés",
            .cancelSelectionShort: "Annuler",
            .clearSelection: "Désélectionner",
            .deleteSelected: "Supprimer sél.",
        ],
        .de: [
            .openShelf: "Dimensionstasche öffnen",
            .collapseShelf: "Dimensionstasche schließen",
            .swallowClipboard: "Zwischenablage verschlucken",
            .hideCat: "Desktop-Katze vorübergehend ausblenden",
            .showCat: "Desktop-Katze einblenden",
            .openStorage: "Speicherordner im Finder öffnen",
            .settingsItem: "Einstellungen…",
            .clearVoid: "Dimensionstasche leeren",
            .about: "Über VoidCat",
            .githubHome: "GitHub-Projektseite",
            .quit: "VoidCat beenden",
            .hidden: "Ausgeblendet",
            .aboutBody: "Eine schwarze Katze am Bildschirmrand, deine temporäre Zwischenablage.\nZieh etwas hinein und sie verschluckt es; klicke, um Miniaturen auszuspucken, die du wieder herausziehen kannst.",
            .ok: "OK",
            .openGitHub: "GitHub öffnen",
            .version: "Version",
            .settingsTitle: "VoidCat-Einstellungen",
            .appearanceLanguage: "Erscheinungsbild & Sprache",
            .language: "Sprache",
            .followSystem: "System folgen",
            .dockEdge: "Andockseite",
            .leftSide: "Links",
            .rightSide: "Rechts",
            .behavior: "Verhalten",
            .autoCollapse: "Nach Klick außerhalb oder Herausziehen automatisch einklappen",
            .autoCollapseDetail: "Ist dies aus, bleibt die Tasche offen, bis du sie selbst schließt.",
            .autoCatch: "Neue Bildschirmfotos automatisch verschlucken (Schreibtisch + Zwischenablage)",
            .autoCatchDetail: "Standardmäßig aus. Ist dies an, landen neue Bildschirmfotos direkt in der Tasche.",
            .sound: "Schluck- und Spuckgeräusche",
            .soundDetail: "Spielt einen leisen Ton beim Verschlucken von Dateien oder Öffnen der Tasche.",
            .launchAtLogin: "Beim Anmelden öffnen",
            .launchAtLoginDetail: "Startet VoidCat automatisch nach der Anmeldung am Mac.",
            .storage: "Speicher",
            .openStorageShort: "Im Finder zeigen",
            .catTooltip: "Klicken zum Ausspucken/Einklappen · Rechtsklick für mehr · Gedrückt halten zum Verschieben, loslassen zum Andocken",
            .dockLeft: "Links andocken",
            .dockRight: "Rechts andocken",
            .collapse: "Einklappen",
            .delete: "Löschen",
            .copied: "Kopiert",
            .open: "Öffnen",
            .copyImage: "Bild kopieren",
            .recognizeText: "Text im Bild erkennen",
            .copiedImage: "Bild kopiert",
            .copyText: "Text kopieren",
            .copiedLink: "Link kopiert",
            .unpin: "Lösen",
            .pin: "Anheften (beim Herausziehen behalten)",
            .clearShort: "Leeren",
            .clearHelp: "Dimensionstasche leeren",
            .empty: "Leer",
            .clipboardEmpty: "Die Zwischenablage ist leer",
            .launchAtLoginFailed: "Zum Aktivieren des Starts bei der Anmeldung aus „Programme“ ausführen",
            .imageLoadFailed: "Bild konnte nicht gelesen werden",
            .noTextRecognized: "Kein Text erkannt",
            .screenshotPrefix: "Bildschirmfoto",
            .catStyle: "Katzenstil",
            .catClassicBlack: "Klassische Schwarzkatze",
            .catOrangeTabby: "Rote Tigerkatze",
            .dragAllShort: "Alle ziehen",
            .dragAllHelp: "Gedrückt halten, um alle Objekte zusammen herauszuziehen",
            .quickLook: "Übersicht",
            .revealInFinder: "Im Finder zeigen",
            .compressJPEG: "Als JPEG komprimieren & kopieren",
            .fileMissing: "Originaldatei verschoben oder gelöscht",
            .cleanMissing: "Fehlende Objekte entfernen",
            .movedToTop: "Bereits enthalten, nach oben geschoben",
            .dragSelectedShort: "Auswahl ziehen",
            .dragSelectedHelp: "Ausgewählte Objekte gemeinsam herausziehen",
            .cancelSelectionShort: "Abbrechen",
            .clearSelection: "Auswahl aufheben",
            .deleteSelected: "Auswahl löschen",
        ],
        .pt: [
            .openShelf: "Abrir a bolsa do vazio",
            .collapseShelf: "Fechar a bolsa do vazio",
            .swallowClipboard: "Engolir a área de transferência",
            .hideCat: "Ocultar o gato da mesa",
            .showCat: "Mostrar o gato da mesa",
            .openStorage: "Abrir a pasta de armazenamento no Finder",
            .settingsItem: "Ajustes…",
            .clearVoid: "Esvaziar a bolsa do vazio",
            .about: "Sobre o VoidCat",
            .githubHome: "Página do projeto no GitHub",
            .quit: "Encerrar o VoidCat",
            .hidden: "Oculto",
            .aboutBody: "Um gato preto grudado na borda da tela, seu ponto de passagem temporário.\nArraste coisas e ele engole; clique para cuspir miniaturas que você pode pegar e arrastar.",
            .ok: "OK",
            .openGitHub: "Abrir o GitHub",
            .version: "Versão",
            .settingsTitle: "Ajustes do VoidCat",
            .appearanceLanguage: "Aparência e idioma",
            .language: "Idioma",
            .followSystem: "Seguir o sistema",
            .dockEdge: "Borda de fixação",
            .leftSide: "Esquerda",
            .rightSide: "Direita",
            .behavior: "Comportamento",
            .autoCollapse: "Recolher automaticamente após clique fora ou arrastar para fora",
            .autoCollapseDetail: "Quando desativado, a bolsa fica aberta até você fechá-la.",
            .autoCatch: "Engolir automaticamente novas capturas (mesa + área de transferência)",
            .autoCatchDetail: "Desativado por padrão. Quando ativado, novas capturas entram direto na bolsa.",
            .sound: "Efeitos sonoros ao engolir e cuspir",
            .soundDetail: "Toca um som suave ao engolir arquivos ou abrir a bolsa.",
            .launchAtLogin: "Abrir ao iniciar sessão",
            .launchAtLoginDetail: "Inicia o VoidCat automaticamente depois de iniciar sessão no Mac.",
            .storage: "Armazenamento",
            .openStorageShort: "Mostrar no Finder",
            .catTooltip: "Clique para cuspir ou recolher · Clique direito para mais · Segure para arrastar, solte para grudar na borda",
            .dockLeft: "Fixar à esquerda",
            .dockRight: "Fixar à direita",
            .collapse: "Recolher",
            .delete: "Excluir",
            .copied: "Copiado",
            .open: "Abrir",
            .copyImage: "Copiar imagem",
            .recognizeText: "Reconhecer texto da imagem",
            .copiedImage: "Imagem copiada",
            .copyText: "Copiar texto",
            .copiedLink: "Link copiado",
            .unpin: "Desafixar",
            .pin: "Fixar (não remove ao arrastar)",
            .clearShort: "Esvaziar",
            .clearHelp: "Esvaziar a bolsa do vazio",
            .empty: "Vazio",
            .clipboardEmpty: "A área de transferência está vazia",
            .launchAtLoginFailed: "Execute a partir de Aplicativos para ativar a abertura ao iniciar sessão",
            .imageLoadFailed: "Não foi possível ler a imagem",
            .noTextRecognized: "Nenhum texto reconhecido",
            .screenshotPrefix: "Captura",
            .catStyle: "Estilo do gato",
            .catClassicBlack: "Gato preto clássico",
            .catOrangeTabby: "Laranja rajado",
            .dragAllShort: "Arrastar tudo",
            .dragAllHelp: "Segure para arrastar todos os itens de uma vez",
            .quickLook: "Visualização Rápida",
            .revealInFinder: "Mostrar no Finder",
            .compressJPEG: "Comprimir para JPEG e copiar",
            .fileMissing: "Arquivo original movido ou excluído",
            .cleanMissing: "Remover itens ausentes",
            .movedToTop: "Já está na bolsa, movido para o topo",
            .dragSelectedShort: "Arrastar sel.",
            .dragSelectedHelp: "Arraste para exportar os itens selecionados",
            .cancelSelectionShort: "Cancelar",
            .clearSelection: "Limpar seleção",
            .deleteSelected: "Apagar sel.",
        ],
        .ru: [
            .openShelf: "Открыть карман пустоты",
            .collapseShelf: "Свернуть карман пустоты",
            .swallowClipboard: "Проглотить буфер обмена",
            .hideCat: "Скрыть кота с рабочего стола",
            .showCat: "Показать кота на рабочем столе",
            .openStorage: "Открыть папку хранения в Finder",
            .settingsItem: "Настройки…",
            .clearVoid: "Очистить карман пустоты",
            .about: "О VoidCat",
            .githubHome: "Страница проекта на GitHub",
            .quit: "Завершить VoidCat",
            .hidden: "Скрыт",
            .aboutBody: "Чёрный кот на краю экрана — временная перевалочная станция.\nПеретащите файлы, и он их проглотит; нажмите, чтобы выплюнуть миниатюры, которые можно снова перетащить.",
            .ok: "OK",
            .openGitHub: "Открыть GitHub",
            .version: "Версия",
            .settingsTitle: "Настройки VoidCat",
            .appearanceLanguage: "Внешний вид и язык",
            .language: "Язык",
            .followSystem: "Как в системе",
            .dockEdge: "Край закрепления",
            .leftSide: "Слева",
            .rightSide: "Справа",
            .behavior: "Поведение",
            .autoCollapse: "Сворачивать после клика снаружи или перетаскивания",
            .autoCollapseDetail: "Если выключено, карман остаётся открытым, пока вы его не закроете.",
            .autoCatch: "Автоматически проглатывать новые снимки экрана (рабочий стол + буфер обмена)",
            .autoCatchDetail: "По умолчанию выключено. Если включить, новые снимки экрана сразу попадают в карман.",
            .sound: "Звуки проглатывания и выплёвывания",
            .soundDetail: "Тихий звук при проглатывании файлов или открытии кармана.",
            .launchAtLogin: "Запускать при входе",
            .launchAtLoginDetail: "Автоматически запускать VoidCat после входа в Mac.",
            .storage: "Хранилище",
            .openStorageShort: "Показать в Finder",
            .catTooltip: "Нажмите, чтобы выплюнуть или убрать · Правый клик — ещё · Удерживайте для перемещения, отпустите — прилипнет к краю",
            .dockLeft: "Закрепить слева",
            .dockRight: "Закрепить справа",
            .collapse: "Свернуть",
            .delete: "Удалить",
            .copied: "Скопировано",
            .open: "Открыть",
            .copyImage: "Скопировать изображение",
            .recognizeText: "Распознать текст на изображении",
            .copiedImage: "Изображение скопировано",
            .copyText: "Скопировать текст",
            .copiedLink: "Ссылка скопирована",
            .unpin: "Открепить",
            .pin: "Закрепить (не удалять при перетаскивании)",
            .clearShort: "Очистить",
            .clearHelp: "Очистить карман пустоты",
            .empty: "Пусто",
            .clipboardEmpty: "Буфер обмена пуст",
            .launchAtLoginFailed: "Запустите из папки «Программы», чтобы включить автозапуск",
            .imageLoadFailed: "Не удалось прочитать изображение",
            .noTextRecognized: "Текст не распознан",
            .screenshotPrefix: "Снимок",
            .catStyle: "Стиль кота",
            .catClassicBlack: "Классический чёрный",
            .catOrangeTabby: "Рыжий полосатый",
            .dragAllShort: "Вытащить всё",
            .dragAllHelp: "Удерживайте, чтобы перетащить все элементы сразу",
            .quickLook: "Быстрый просмотр",
            .revealInFinder: "Показать в Finder",
            .compressJPEG: "Сжать в JPEG и скопировать",
            .fileMissing: "Исходный файл перемещён или удалён",
            .cleanMissing: "Удалить недоступные",
            .movedToTop: "Уже в кармане, перемещено в начало",
            .dragSelectedShort: "Вытащить выбр.",
            .dragSelectedHelp: "Потяните, чтобы вытащить выбранные элементы",
            .cancelSelectionShort: "Отмена",
            .clearSelection: "Снять выбор",
            .deleteSelected: "Удалить выбр.",
        ],
        .it: [
            .openShelf: "Apri la sacca del vuoto",
            .collapseShelf: "Chiudi la sacca del vuoto",
            .swallowClipboard: "Inghiotti gli appunti",
            .hideCat: "Nascondi il gatto dalla scrivania",
            .showCat: "Mostra il gatto sulla scrivania",
            .openStorage: "Apri la cartella di archiviazione nel Finder",
            .settingsItem: "Impostazioni…",
            .clearVoid: "Svuota la sacca del vuoto",
            .about: "Informazioni su VoidCat",
            .githubHome: "Pagina del progetto su GitHub",
            .quit: "Esci da VoidCat",
            .hidden: "Nascosto",
            .aboutBody: "Un gatto nero attaccato al bordo dello schermo, il tuo punto di passaggio temporaneo.\nTrascina qualcosa e lo inghiotte; fai clic per sputare miniature da riprendere e trascinare.",
            .ok: "OK",
            .openGitHub: "Apri GitHub",
            .version: "Versione",
            .settingsTitle: "Impostazioni di VoidCat",
            .appearanceLanguage: "Aspetto e lingua",
            .language: "Lingua",
            .followSystem: "Segui il sistema",
            .dockEdge: "Bordo di aggancio",
            .leftSide: "Sinistra",
            .rightSide: "Destra",
            .behavior: "Comportamento",
            .autoCollapse: "Chiudi automaticamente dopo un clic esterno o un trascinamento",
            .autoCollapseDetail: "Se disattivato, la sacca resta aperta finché non la chiudi.",
            .autoCatch: "Inghiotti automaticamente i nuovi screenshot (scrivania + appunti)",
            .autoCatchDetail: "Disattivato per impostazione predefinita. Se attivo, i nuovi screenshot entrano direttamente nella sacca.",
            .sound: "Effetti sonori di ingestione e sputo",
            .soundDetail: "Riproduce un suono leggero quando inghiotte file o apre la sacca.",
            .launchAtLogin: "Apri all’accesso",
            .launchAtLoginDetail: "Avvia VoidCat automaticamente dopo l’accesso al Mac.",
            .storage: "Archiviazione",
            .openStorageShort: "Mostra nel Finder",
            .catTooltip: "Clic per sputare o riporre · Clic destro per altro · Tieni premuto per trascinare, rilascia per agganciare al bordo",
            .dockLeft: "Aggancia a sinistra",
            .dockRight: "Aggancia a destra",
            .collapse: "Chiudi",
            .delete: "Elimina",
            .copied: "Copiato",
            .open: "Apri",
            .copyImage: "Copia immagine",
            .recognizeText: "Riconosci il testo nell’immagine",
            .copiedImage: "Immagine copiata",
            .copyText: "Copia testo",
            .copiedLink: "Link copiato",
            .unpin: "Rimuovi fissaggio",
            .pin: "Fissa (non eliminare se trascinato fuori)",
            .clearShort: "Svuota",
            .clearHelp: "Svuota la sacca del vuoto",
            .empty: "Vuoto",
            .clipboardEmpty: "Gli appunti sono vuoti",
            .launchAtLoginFailed: "Esegui da Applicazioni per attivare l’avvio all’accesso",
            .imageLoadFailed: "Impossibile leggere l’immagine",
            .noTextRecognized: "Nessun testo riconosciuto",
            .screenshotPrefix: "Istantanea",
            .catStyle: "Stile del gatto",
            .catClassicBlack: "Gatto nero classico",
            .catOrangeTabby: "Rosso tigrato",
            .dragAllShort: "Trascina tutto",
            .dragAllHelp: "Tieni premuto per trascinare fuori tutti gli elementi insieme",
            .quickLook: "Visualizzazione rapida",
            .revealInFinder: "Mostra nel Finder",
            .compressJPEG: "Comprimi in JPEG e copia",
            .fileMissing: "File originale spostato o eliminato",
            .cleanMissing: "Rimuovi elementi mancanti",
            .movedToTop: "Già presente, spostato in cima",
            .dragSelectedShort: "Trascina sel.",
            .dragSelectedHelp: "Trascina per esportare gli elementi selezionati",
            .cancelSelectionShort: "Annulla",
            .clearSelection: "Deseleziona",
            .deleteSelected: "Elimina sel.",
        ],
        .ar: [
            .openShelf: "فتح جيب الفراغ",
            .collapseShelf: "طي جيب الفراغ",
            .swallowClipboard: "ابتلاع الحافظة",
            .hideCat: "إخفاء قط سطح المكتب مؤقتًا",
            .showCat: "إظهار قط سطح المكتب",
            .openStorage: "فتح مجلد التخزين في Finder",
            .settingsItem: "الإعدادات…",
            .clearVoid: "إفراغ جيب الفراغ",
            .about: "حول VoidCat",
            .githubHome: "صفحة المشروع على GitHub",
            .quit: "إنهاء VoidCat",
            .hidden: "مخفي",
            .aboutBody: "قطة سوداء ملتصقة بحافة الشاشة، محطة مؤقتة لأغراضك.\nاسحب الأشياء إليها لتبتلعها، وانقر لتُخرج صورًا مصغّرة يمكنك أخذها وسحبها.",
            .ok: "حسنًا",
            .openGitHub: "فتح GitHub",
            .version: "الإصدار",
            .settingsTitle: "إعدادات VoidCat",
            .appearanceLanguage: "المظهر واللغة",
            .language: "اللغة",
            .followSystem: "اتباع النظام",
            .dockEdge: "حافة التثبيت",
            .leftSide: "اليسار",
            .rightSide: "اليمين",
            .behavior: "السلوك",
            .autoCollapse: "الطي تلقائيًا بعد النقر خارجًا أو السحب للخارج",
            .autoCollapseDetail: "عند الإيقاف، يبقى الجيب مفتوحًا حتى تغلقه بنفسك.",
            .autoCatch: "ابتلاع لقطات الشاشة الجديدة تلقائيًا (سطح المكتب + الحافظة)",
            .autoCatchDetail: "متوقف افتراضيًا. عند التشغيل، تدخل لقطات الشاشة الجديدة إلى الجيب تلقائيًا.",
            .sound: "مؤثرات صوتية للابتلاع والإخراج",
            .soundDetail: "تشغيل صوت خفيف عند ابتلاع الملفات أو فتح الجيب.",
            .launchAtLogin: "التشغيل عند تسجيل الدخول",
            .launchAtLoginDetail: "تشغيل VoidCat تلقائيًا بعد تسجيل الدخول إلى Mac.",
            .storage: "التخزين",
            .openStorageShort: "إظهار في Finder",
            .catTooltip: "انقر للإخراج أو الطي · انقر بزر الفأرة الأيمن للمزيد · اضغط مطولًا للسحب، وأفلت ليلتصق بالحافة",
            .dockLeft: "التثبيت على اليسار",
            .dockRight: "التثبيت على اليمين",
            .collapse: "طي",
            .delete: "حذف",
            .copied: "تم النسخ",
            .open: "فتح",
            .copyImage: "نسخ الصورة",
            .recognizeText: "التعرّف على نص الصورة",
            .copiedImage: "تم نسخ الصورة",
            .copyText: "نسخ النص",
            .copiedLink: "تم نسخ الرابط",
            .unpin: "إلغاء التثبيت",
            .pin: "تثبيت (لا يُحذف عند السحب للخارج)",
            .clearShort: "إفراغ",
            .clearHelp: "إفراغ جيب الفراغ",
            .empty: "فارغ",
            .clipboardEmpty: "الحافظة فارغة",
            .launchAtLoginFailed: "شغّل من مجلد التطبيقات لتفعيل التشغيل عند تسجيل الدخول",
            .imageLoadFailed: "تعذّرت قراءة الصورة",
            .noTextRecognized: "لم يتم التعرّف على نص",
            .screenshotPrefix: "لقطة",
            .catStyle: "نمط القطة",
            .catClassicBlack: "قطة سوداء كلاسيكية",
            .catOrangeTabby: "قطة برتقالية مخططة",
            .dragAllShort: "سحب الكل",
            .dragAllHelp: "اضغط مطولًا لسحب كل العناصر المحفوظة دفعة واحدة",
            .quickLook: "معاينة سريعة",
            .revealInFinder: "إظهار في Finder",
            .compressJPEG: "ضغط إلى JPEG ونسخه",
            .fileMissing: "تم نقل الملف الأصلي أو حذفه",
            .cleanMissing: "إزالة العناصر المفقودة",
            .movedToTop: "موجود بالفعل، تم نقله للأعلى",
            .dragSelectedShort: "سحب المحدد",
            .dragSelectedHelp: "اسحب لتصدير العناصر المحددة",
            .cancelSelectionShort: "إلغاء",
            .clearSelection: "إلغاء التحديد",
            .deleteSelected: "حذف المحدد",
        ],
    ]
}
