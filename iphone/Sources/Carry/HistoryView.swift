import SwiftUI

struct History: View {
  @Environment(Diary.self) private var d
  private var color: Color { d.protein ? .rust : .pencil }
  private var metric: String { d.protein ? "Protein" : "Calories" }

  private func value(_ day: DayTotal) -> Double {
    d.protein ? day.protein : day.calories
  }

  var body: some View {
    @Bindable var d = d
    let history = d.history()
    let dates = (1...d.period).map { d.date($0) }
    let cutoff = dates.last!
    let older = d.index?.loggedDays.filter { $0 < cutoff } ?? []
    VStack(spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(history.average.map { number(value($0).rounded()) } ?? "—")
          .font(.pantry(36)).foregroundStyle(color)
        Text(d.protein ? "g protein / day" : "kcal / day").font(.gramLabel).foregroundStyle(
          Color.muted)
        Spacer()
      }.padding(.vertical, 6).accessibilityElement(children: .combine)
      if history.average != nil {
        chart(history, dates: dates)
        if history.days.contains(where: { $0?.estimated == true }) {
          Text("Hollow dots are estimates. The list shows actual logs.")
            .font(.gramCaption).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            .padding(
              .top, 4)
        }
      } else {
        Text("No complete days in this period.").foregroundStyle(Color.muted).font(.gramLabel)
          .padding(.vertical, 12)
      }
      HStack {
        Text("DAY").foregroundStyle(Color.muted)
        Spacer()
        Menu {
          Picker("Metric", selection: $d.protein) {
            Text("Calories").tag(false)
            Text("Protein").tag(true)
          }
        } label: {
          HStack(spacing: 5) {
            Text(d.protein ? "PROTEIN" : "KCAL")
            Image(systemName: "chevron.down")
          }.foregroundStyle(color).frame(minWidth: 72, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
        }.accessibilityLabel("Show metric, \(metric)")
      }.font(.system(size: 11, weight: .semibold)).tracking(1)
      Divider().overlay(Color.muted.opacity(0.4))
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(dates + older, id: \.self) { date in
            let total = d.index?.totals[date]
            Button {
              d.select(date)
            } label: {
              HStack {
                Text(
                  date == dates[0] ? "Yesterday" : date.formatted(.dateTime.weekday().month().day())
                )
                Spacer()
                Text(total.map { number(value($0)) + (d.protein ? "g" : "") } ?? "—")
                  .foregroundStyle(color).monospacedDigit()
              }.font(.gramBody).frame(minHeight: 45).contentShape(Rectangle())
            }
            Divider()
          }
        }
      }.refreshable { await d.refresh() }
    }
  }

  private func chart(_ history: HistorySummary, dates: [Date]) -> some View {
    let values = history.days.map { $0.map(value) }
    let points = values.compactMap { $0 }
    let low = points.min() ?? 0
    let high = points.max() ?? 0
    let mid = (low + high) / 2
    let span = max(high - low, mid * 0.1, 1)
    let average = history.average.map(value) ?? mid
    let count = dates.count
    return VStack(spacing: 2) {
      Canvas { ctx, size in
        let step = size.width / CGFloat(count)
        func y(_ amount: Double) -> CGFloat {
          size.height * (0.5 - 0.78 * (amount - mid) / span)
        }
        var rule = Path()
        rule.move(to: CGPoint(x: 0, y: y(average)))
        rule.addLine(to: CGPoint(x: size.width, y: y(average)))
        ctx.stroke(
          rule, with: .color(.muted.opacity(0.4)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 4]))
        var line = Path()
        let radius: CGFloat = count == 30 ? 2.3 : 3.4
        var dots = [(CGRect, Bool)]()
        for i in values.indices.reversed() {
          guard let amount = values[i] else { continue }
          let point = CGPoint(x: (CGFloat(count - i) - 0.5) * step, y: y(amount))
          if line.isEmpty { line.move(to: point) } else { line.addLine(to: point) }
          dots.append(
            (
              CGRect(
                x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius),
              history.days[i]?.estimated == true
            ))
        }
        ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        for (rect, estimated) in dots {
          let dot = Path(ellipseIn: rect)
          ctx.fill(dot, with: .color(estimated ? .paper : color))
          ctx.stroke(dot, with: .color(color), lineWidth: 1.4)
        }
      }.frame(height: 74)
      GeometryReader { proxy in
        ForEach(dates.indices.reversed(), id: \.self) { i in
          if count <= 14 || i % 7 == 0 {
            let x = (CGFloat(count - i) - 0.5) * proxy.size.width / CGFloat(count)
            Text(
              count > 14
                ? dates[i].formatted(.dateTime.day())
                : dates[i].formatted(.dateTime.weekday(.narrow))
            )
            .font(.system(size: 11)).foregroundStyle(Color.muted).fixedSize()
            .position(x: min(proxy.size.width - 7, x), y: 8)
          }
        }
      }.frame(height: 16).accessibilityHidden(true)
    }.overlay {
      HStack(spacing: 0) {
        ForEach(dates.indices.reversed(), id: \.self) { i in
          Button {
            d.select(dates[i])
          } label: {
            Color.clear.contentShape(Rectangle())
          }.accessibilityLabel(dates[i].formatted(date: .abbreviated, time: .omitted))
            .accessibilityValue(
              values[i].map {
                (history.days[i]?.estimated == true ? "Estimated " : "") + number($0)
                  + (d.protein ? " grams" : " calories")
              } ?? "No data")
        }
      }
    }
  }
}
