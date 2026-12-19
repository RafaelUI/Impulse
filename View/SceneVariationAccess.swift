import SwiftUI

// MARK: - Безопасный доступ к вариациям сцены
//
// У каждой вариации свой текст (text — plain-копия, textData — RTF). Редактор ВСЕГДА привязан
// к вариации по её id, а не по индексу во вкладках. Поэтому, даже если SwiftUI на мгновение
// оставит старый NSTextView, он может писать только в «свою» вариацию — перетереть чужую нельзя.
// Смену вариации в UI дополнительно закрепляет `.id(activeVariationID)` на RichTextEditor:
// при переключении создаётся новый NSTextView и загружает текст выбранной вариации.

enum VariationIndex {
    /// Индекс активной вкладки после удаления вкладки `removed`. Активной остаётся ТА ЖЕ вариация,
    /// если удалена не она; если удалена активная — ближайшая соседняя.
    static func active(afterRemoving removed: Int, active: Int, newCount: Int) -> Int {
        guard newCount > 0 else { return 0 }
        let next: Int
        if removed < active {
            next = active - 1
        } else {
            next = active          // удалена активная (сдвинется следующая) или вкладка правее
        }
        return min(max(next, 0), newCount - 1)
    }
}

extension ScreenScene {

    /// У старых сцен variationsData пуст, а геттер каждый раз отдаёт НОВУЮ вариацию со случайным id.
    /// Один раз записываем её, чтобы id стал постоянным.
    func materializeVariationsIfNeeded() {
        if variationsData.isEmpty { variations = variations }
    }

    /// id вариации по индексу вкладки (индекс зажимается в допустимый диапазон).
    func variationID(at index: Int) -> UUID? {
        let vars = variations
        guard !vars.isEmpty else { return nil }
        return vars[min(max(index, 0), vars.count - 1)].id
    }

    /// Привязка к plain-тексту КОНКРЕТНОЙ вариации.
    func textBinding(forVariation id: UUID) -> Binding<String> {
        Binding(
            get: { self.variations.first { $0.id == id }?.text ?? "" },
            set: { newValue in
                var vars = self.variations
                guard let i = vars.firstIndex(where: { $0.id == id }), vars[i].text != newValue else { return }
                vars[i].text = newValue
                self.variations = vars
            }
        )
    }

    /// Привязка к RTF КОНКРЕТНОЙ вариации.
    func rtfBinding(forVariation id: UUID) -> Binding<Data> {
        Binding(
            get: { self.variations.first { $0.id == id }?.textData ?? Data() },
            set: { newValue in
                var vars = self.variations
                guard let i = vars.firstIndex(where: { $0.id == id }), vars[i].textData != newValue else { return }
                vars[i].textData = newValue
                self.variations = vars
            }
        )
    }

    /// Удаляет вкладку, перенумеровывает названия и возвращает новый активный индекс.
    func removeVariation(at index: Int, active: Int) -> Int {
        var vars = variations
        guard vars.count > 1, vars.indices.contains(index) else { return active }
        vars.remove(at: index)
        for i in vars.indices { vars[i].title = "Variation \(i + 1)" }
        variations = vars
        return VariationIndex.active(afterRemoving: index, active: active, newCount: vars.count)
    }
}
