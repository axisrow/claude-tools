# Рисунки и последовательные кадры

## Выбор выразительной позы

В изученном наборе HANGSEED персонаж узнаётся по форме головы, тяжёлым векам, складкам под глазами, зелёной коже, вытянутым красно-коричневым губам и тонким чёрным контурам. Оставляй крупную голову и пространство для главного жеста. При взгляде в сторону меняй положение зрачков, сохраняя разрез глаз. При объятии пальцы следуют за предметом, локоть остаётся опорой. Переход от прищура к широко открытым глазам хорошо читается даже в маленьком размере.

Отдавай приоритет приложенному рисунку. Синяя футболка, жилет, значок, сердце и облачко были деталями конкретных примеров. Добавляй их только если они нужны для выбранной сцены. Не переноси интерфейс Telegram в рисунок.

## Первая поза

Подставь фактическое описание сцены и убери ненужные подсказки. Сначала посмотри локальные входные изображения через `view_image`. Для адаптации известного исходника используй путь к нему в `referenced_image_paths` и `transparent_background=true`. Роли всех входных изображений перечисли в промпте.

```text
Use case: illustration-story
Asset: one square Telegram sticker, the opening pose of a short hand-drawn reaction.
Image 1 is the user-provided source. Adapt the single Pepe [which one and what to retain]. Image 2 is a style reference only [if supplied]. Remove surrounding stickers, chat interface, clock and ticks.
Action: [facial expression, viewpoint, direction of gaze, hands and prop position]. Leave space for [largest movement].
Style: old-school hand-drawn meme, double-lobed green forehead, heavy eyelids with sparse curved creases, expressive black pupils, white catchlights, long russet lips. Thin confident black contours and broad opaque flat fills. Keep the silhouette readable at chat size.
Frame: chest-up, full outline and rounded base inside the square with transparent padding. True alpha outside, solid eye whites inside. No gradients, textures, shadow, outer white border, caption or signature. One drawing only.
```

## Следующая поза

```text
Use case: identity-preserve
Image 1 is the approved master. Image 2 is the previous pose. Edit Image 2 in place, matching Image 1 for palette, scale and proportions.
One change: [exact movement and its endpoint relative to the eyes, lips or object]. Keep [specific details and counts] identical. The upper head, shoulders and [pin or other fixed landmarks] remain registered to the same locations.
Keep the original canvas and line thickness. Preserve the flat colors and true transparent background. No text, new objects or motion trails. Return one square cel.
```

Для правки первого кадра с одним входом скажи «Edit Image 1 in place». Если в движении один из предыдущих кадров уже подходит для обратного пути, сошлись на его номере в расписании второй раз. Осмысленное изменение позы делай в рисунке, не подменяй движение поворотом или растяжением одной картинки.

## Два проверенных приёма

- **«Съел свой ответ»**. Три точки сначала висят в облачке. Язык вылетает вправо и вверх, затем кончик загибается влево под всеми тремя точками. В следующем кадре облачко исчезает, все три точки остаются на языке. Надутые щёки, взгляд в сторону, глоток. Сохраняй число точек до глотка.
- **«От всего сердца»**. Открытые глаза, взгляд вниз, объятие с закрытыми глазами. Для первого и второго ударов нужны две разные амплитуды сердца и блика. При возвращении на мгновение видны отражения сердечек в зрачках. На стыке цикла поставь этот же выразительный рисунок.

Проверяй мелкие детали в миниатюре. Если цвет важной детали меняется только в одном кадре, исправь этот кадр с `precise-object-edit`, явно разделив изображение для правки и цветовой образец. Сохрани исходный файл до проверки замены.
