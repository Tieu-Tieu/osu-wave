import SwiftUI

struct Guide: View {
    var body: some View {
        CompatNavigationStack {
            List {
                Section(L("1 · Скачай карту", "1 · Download a beatmap")) {
                    Link(L("Открыть карты на osu!", "Browse beatmaps on osu!"), destination: URL(string: "https://osu.ppy.sh/beatmapsets")!)
                    Text(L("Войди на сайте, выбери карту и нажми «Скачать». Сохрани .osz в «Файлы» → «Загрузки». Не распаковывай архив.", "Sign in on osu!, choose a map and tap Download. Save the .osz in Files → Downloads. Leave it zipped."))
                }
                Section(L("2 · Добавь в библиотеку", "2 · Add it to the library")) {
                    Text(L("Уже есть карта? В «Файлах» выбери .osz → «Поделиться» → osu!wave. Если плеера нет в списке, открой файл через «＋ Импорт».", "Already have a map? In Files, select an .osz → Share → osu!wave. If the player isn't listed, use ＋ Import instead."))
                    Text(L("В плеере нажми «＋ Импорт» → «Обзор» → «Загрузки». Проверь iCloud Drive и «На iPhone» или «На iPad». Выбери файлы .osz или целую папку с .osz и ZIP. После перезапуска импорт папки продолжится, если доступ сохранился.", "Tap ＋ Import → Browse → Downloads. Check iCloud Drive and On My iPhone or On My iPad. Select .osz files or a folder of .osz and ZIP archives. Folder imports resume on restart if access is still available."))
                    Text(L("Игра не нужна. Плеер сохраняет аудио на устройстве. Можно выбрать ZIP с файлами .osu и музыкой или с набором до 64 файлов .osz. Если карта пропущена, проверь формат записи. MP3 и WAV поддерживаются, Ogg пока нет.", "Music stays on your device. Import a ZIP with .osu files and music or up to 64 .osz files. If a map is skipped, check its audio format. MP3 and WAV work. Ogg is currently unsupported."))
                }
                Section(L("3 · Слушай", "3 · Play music")) {
                    Text(L("Открой «Вся музыка», найди название или артиста и нажми на трек. Коснись обложки, чтобы перемотать песню, поставить на паузу или переключить трек. После сворачивания используй Пункт управления или экран блокировки.", "Open All music, search for a title or artist and tap a track. Tap the cover to seek, pause or skip. When the app is in the background, use Control Center or the Lock Screen."))
                    Text(L("Нажми на сердечко в списке или плеере. Любимые треки появятся в меню «Вся музыка» → «Избранное». Повторное нажатие снимает отметку.", "Tap the heart in the list or player. Find your tracks under All music → Favorites. Tap again to remove a favorite."))
                }
                Section("Listening Room") {
                    Text(L("Нажми «Комната» и войди через браузер. Создай комнату или введи код от друга. Сверьте короткий код, затем ведущий нажимает «Впустить».", "Tap Room and sign in through your browser. Create a room or enter your friend’s code. Compare the short code before the host taps Admit."))
                    Text(L("Нужна одинаковая запись на обоих устройствах. Если её нет, открой карту в комнате, скачай и импортируй её. «К плееру» оставляет тебя в комнате. Вернуться можно по плашке Listening Room.", "Both devices need the same recording. If it’s missing, open the map from the room, download it and import it. Back to player keeps the room open. Tap the Listening Room banner to return."))
                }
                Section(L("Плейлист с компьютера", "Playlists from your computer")) {
                    Text(L("Выбери .wavebackup с ПК для переноса плейлистов и избранного. В «Избранном с ПК» видны и недостающие карты. Музыку добавь отдельно.", "Select a desktop .wavebackup to import playlists and favorites. PC favorites also shows missing maps. Import the music separately."))
                    Text(L("Выбери папку или ZIP с картами .osz и плейлистами .osuwave. В один ZIP можно добавить до 64 плейлистов общим размером до 4 МиБ.", "Choose a folder or ZIP containing .osz maps and .osuwave playlists. One ZIP can include up to 64 playlists totaling 4 MiB."))
                    Text(L("Импортируй .osuwave и выбери плейлист в меню «Вся музыка». В нём только список песен. Нажми «Нет карты» и выбери .osz с нужной записью.", "Import a .osuwave file and choose the playlist under All music. It only contains track references. Tap Missing map and pick the matching .osz."))
                }
            }.navigationTitle(L("Как пользоваться", "Getting started")).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button(L("Готово", "Done")) { dismiss() } }
        }
    }
    @Environment(\.dismiss) private var dismiss
}
