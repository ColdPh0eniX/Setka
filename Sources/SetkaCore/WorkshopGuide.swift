/// Shared by the first-run card, settings and the read-only CLI. Plain text only.
/// Do not interpolate a local path, identity, manifest or other untrusted content.
public enum WorkshopGuide {
    public static let agentPrompt = """
    Помоги мне пользоваться полкой «Мастерская» в Сетке для macOS. Работай только с теми проектами, которые я назову. Если у тебя нет доступа к моему Mac и терминалу, скажи об этом.

    Найди установленную Setka.app (обычно /Applications/Setka.app). Внутри открой Contents/Resources/AGENTS.md, а для ярлыков также GUIDE.md и WORKSHOP_STANDARD.md из той же папки. Используй встроенный Contents/MacOS/setka-cli. Сначала выполни help и workshop status. Кратко расскажи, что можно добавить, и предложи подходящий вариант для моего проекта. Пока нет конкретного поручения, ничего не меняй.

    По моей просьбе покажи или скрой полку. Для workshop on или workshop off сначала используй --dry-run и --reason с причиной, затем при разрешении повтори без --dry-run. Сверь workshop status. При отказе остановись, не меняй права или настройки в обход Сетки.

    Для ярлыка найди готовую .app или локальный веб-прототип с index.html. Не запускай команды из проекта. Проверь значок, стадию и дубликаты по стандарту. Покажи, что именно будет открываться. Для размещения следуй GUIDE.md, сохрани возможность отмены. Проверь validate-manifest и status --path, включая loaded, selectedForShelf и workshopEnabled. Не выдавай наличие файла за запуск. Сообщи результат и как его отменить.
    """
}
