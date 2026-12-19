/// Shared copy for the human interface and the read-only CLI.
public enum SetkaIntroduction {
    public static let purpose = "Поиск и запуск приложений на Mac"
    public static let credit = "Сделано в Мастерской"
    public static let brand = "Лана Оркестра"
    public static let principle = "Ты решаешь, что поручить ИИ, и проверяешь результат в привычном интерфейсе."
    public static let copyright = "© Антон Грушин"
    public static let site = "lanaorchestra.com"
    public static let aboutText = """
    Сетка
    \(purpose)
    \(credit) \(brand)
    \(principle)
    \(copyright)
    https://\(site)/
    Для личного некоммерческого использования. Условия в Contents/Resources/LICENSE.
    """

    public static let add = "Помести приложение в папку «Программы», и оно появится в Сетке."
    public static let folders = "Чтобы собрать папку, перетащи один значок на другой и немного подержи."
    public static let search = "После показа набери название приложения и нажми Enter, чтобы открыть его."
    public static let pages = "Нажми на точку, чтобы сменить страницу. Ещё можно смахнуть вбок."
    public static let pageManager = "Здесь можно посмотреть все страницы, переименовать их и изменить порядок."
    public static let workshop = "На полку можно добавить своё приложение или веб-прототип. Скопируй текст и вставь его в чат с агентом, у которого есть доступ к Mac."
    public static let settings = "Шестерёнка открывает настройки. В разделе «Основные» можно показать или скрыть полку. Ярлыки сохранятся."
    public static let replay = "Повторить показ можно в «О Сетке» или по кнопке «?» в настройках."
    public static let tourText = """
    \(add)
    1. Поиск. \(search)
    2. Страницы. \(pages) Кнопка «Страницы» находится внизу справа. \(pageManager) \(folders)
    3. Мастерская. \(workshop) \(settings)
    \(replay)
    Команда agent-prompt выводит текст для агента. Команда workshop status проверяет состояние полки.
    """
}
