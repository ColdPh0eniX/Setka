/// Shared copy for the human interface and the read-only CLI.
/// Read the current language when needed, including on a second tour.
public enum SetkaIntroduction {
    public static var name: String { L10n.text("Сетка", "Setka") }
    public static var purpose: String {
        L10n.text("Поиск и запуск приложений на Mac", "Find and launch apps on your Mac")
    }
    public static var credit: String { L10n.text("Сделано в Мастерской", "Made at") }
    public static var brand: String { L10n.text("Лана Оркестра", "Lana Orchestra") }
    public static var principle: String {
        L10n.text("Ты решаешь, что поручить ИИ, и проверяешь результат в привычном интерфейсе.",
                  "You choose what to ask AI to do and check the result in a familiar interface.")
    }
    public static var copyright: String { L10n.text("© Антон Грушин", "© Anton Grushin") }
    public static let site = "lanaorchestra.com"
    public static var aboutText: String {
        let terms = L10n.text("Для личного некоммерческого использования. Условия в Contents/Resources/LICENSE.",
                              "For personal, noncommercial use. See Contents/Resources/LICENSE for terms.")
        return """
        \(name)
        \(purpose)
        \(credit) \(brand)
        \(principle)
        \(copyright)
        https://\(site)/
        \(terms)
        """
    }

    public static var add: String {
        L10n.text("Помести приложение в папку «Программы», и оно появится в Сетке.",
                  "Move an app to the Applications folder to see it in Setka.")
    }
    public static var folders: String {
        L10n.text("Чтобы собрать папку, перетащи один значок на другой и немного подержи.",
                  "To create a folder, drag one icon over another and hold it there briefly.")
    }
    public static var search: String {
        L10n.text("После показа набери название приложения и нажми Enter, чтобы открыть его.",
                  "After the tour, type an app’s name and press Return to open it.")
    }
    public static var pages: String {
        L10n.text("Нажми на точку, чтобы сменить страницу. Ещё можно смахнуть вбок.",
                  "Click a dot or swipe sideways to switch pages.")
    }
    public static var pageManager: String {
        L10n.text("Здесь можно посмотреть все страницы, переименовать их и изменить порядок.",
                  "Here you can see all your pages, rename them and change their order.")
    }
    public static var workshop: String {
        L10n.text("На полку можно добавить своё приложение или веб-прототип. Скопируй текст и вставь его в чат с агентом, у которого есть доступ к Mac.",
                  "To add your own app or web prototype to the shelf, copy the prompt and paste it into a chat with an agent that has access to your Mac.")
    }
    public static var settings: String {
        L10n.text("Шестерёнка открывает настройки. В разделе «Основные» можно показать или скрыть полку. Ярлыки сохранятся.",
                  "Click the gear to open Settings. You can show or hide the shelf in General. Your shortcuts will stay there.")
    }
    public static var replay: String {
        L10n.text("Повторить показ можно в «О Сетке» или по кнопке «?» в настройках.",
                  "To replay the tour, open About Setka or click “?” in Settings.")
    }
    public static var tourText: String {
        let searchTitle = L10n.text("Поиск", "Search")
        let pageTitle = L10n.text("Страницы", "Pages")
        let pageButton = L10n.text("Кнопка «Страницы» находится внизу справа.",
                                   "The Pages button is in the lower-right corner.")
        let shelfTitle = L10n.text("Мастерская", "Workshop")
        let commands = L10n.text("Команда agent-prompt выводит текст для агента. Команда workshop status проверяет состояние полки.",
                                 "Run agent-prompt to get the prompt for your agent. Run workshop status to check the shelf.")
        return """
        \(add)
        1. \(searchTitle). \(search)
        2. \(pageTitle). \(pages) \(pageButton) \(pageManager) \(folders)
        3. \(shelfTitle). \(workshop) \(settings)
        \(replay)
        \(commands)
        """
    }
}
