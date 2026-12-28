import Foundation

private var strings = Bundle.main
func setLanguage(_ choice:Int) {
    let code = choice == 1 ? "zh-Hans" : "en"
    if choice != 0, let path = Bundle.main.path(forResource:code, ofType:"lproj") {
        strings = Bundle(path:path) ?? .main
    } else { strings = .main }
}
func tr(_ key:String) -> String {
    strings.localizedString(forKey:key,value:key,table:nil)
}
