/// Shared by the first-run card, settings and the read-only CLI. Plain text only.
/// Do not interpolate a local path, identity, manifest or other untrusted content.
public enum WorkshopGuide {
    public static var agentPrompt: String {
        L10n.text("""
        Помоги мне пользоваться полкой «Мастерская» в Сетке для macOS. Работай только с теми проектами, которые я назову. Если у тебя нет доступа к моему Mac и терминалу, скажи об этом.

        Найди установленную Setka.app (обычно /Applications/Setka.app). Внутри открой Contents/Resources/AGENTS.md, а для ярлыков также GUIDE.md и WORKSHOP_STANDARD.md из той же папки. Используй встроенный Contents/MacOS/setka-cli. Сначала выполни help и workshop status. Кратко расскажи, что можно добавить, и предложи подходящий вариант для моего проекта. Пока нет конкретного поручения, ничего не меняй.

        По моей просьбе покажи или скрой полку. Для workshop on или workshop off сначала используй --dry-run и --reason с причиной, затем при разрешении повтори без --dry-run. Сверь workshop status. При отказе остановись, не меняй права или настройки в обход Сетки.

        Для ярлыка найди готовую .app или локальный веб-прототип с index.html. Не запускай команды из проекта. Проверь значок, стадию и дубликаты по стандарту. Покажи, что именно будет открываться. Для размещения следуй GUIDE.md, сохрани возможность отмены. Проверь validate-manifest и status --path, включая loaded, selectedForShelf и workshopEnabled. Не выдавай наличие файла за запуск. Сообщи результат и как его отменить.
        """, """
        Help me use the Workshop shelf in Setka for macOS. Work only with the projects I name. Tell me if you don’t have access to my Mac or Terminal.

        Find the installed Setka.app (usually /Applications/Setka.app). Inside the app, read Contents/Resources/AGENTS.en.md (AGENTS.md in Russian). For shortcuts, also read GUIDE.en.md and WORKSHOP_STANDARD.md in the same folder. Use the bundled Contents/MacOS/setka-cli. Run help and workshop status first. Briefly explain what I can add and suggest an option for my project. Make no changes until I give you a specific task.

        Show or hide the shelf when I ask. For workshop on or workshop off, first use --dry-run and supply a reason with --reason. If permitted, repeat the command without --dry-run. Verify with workshop status. If access is denied, stop. Do not change permissions or work around Setka’s controls.

        For a shortcut, find a built .app or a local web prototype with index.html. Do not run commands from the project. Check the icon, build stage and possible duplicates against the guidelines. Show me exactly what the shortcut will open. Follow GUIDE.en.md (GUIDE.md in Russian) to add it and keep a way to undo the change. Use validate-manifest and status --path to verify the result, including loaded, selectedForShelf and workshopEnabled. A file’s presence does not prove that the app launched. Tell me the result and how to undo it.
        """)
    }
}
