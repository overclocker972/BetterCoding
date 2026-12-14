import AppKit
import SwiftUI
import DesignSystem
import Execution

// MARK: - Onglet Variables

/// Onglet « Variables » du panneau du bas : liste des variables du dernier
/// rendu Python, et grille de données pour les DataFrame, tableaux et listes.
struct VariablesContent: View {
    @Environment(LiveCoordinator.self) private var live
    @ViewState private var filter = ""
    @ViewState private var selection: String?

    var body: some View {
        let variables = live.output?.variables ?? []
        if variables.isEmpty {
            ContentUnavailableView {
                Label { Text(l: "variables.empty") } icon: { Image(systemName: "tablecells") }
            } description: {
                Text(l: "variables.empty.hint")
            }
        } else {
            HSplitView {
                list(variables)
                    .frame(minWidth: 180, idealWidth: 240, maxWidth: 360)
                detail(variables)
                    .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
            }
            .opacity(live.outputIsStale ? 0.6 : 1)
        }
    }

    private func list(_ variables: [VariableSnapshot]) -> some View {
        let shown = filter.isEmpty
            ? variables
            : variables.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        return VStack(spacing: 0) {
            TextField(L("variables.filter"), text: $filter)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(8)
            List(shown, selection: $selection) { variable in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: variable.table == nil ? "number" : "tablecells")
                            .foregroundStyle(variable.table == nil ? Color.secondary : Color.accentColor)
                            .font(.caption)
                        Text(verbatim: variable.name).fontWeight(.medium)
                    }
                    HStack(spacing: 6) {
                        Text(verbatim: variable.type)
                        if let table = variable.table {
                            Text(verbatim: table.shapeText)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .tag(variable.name)
            }
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder
    private func detail(_ variables: [VariableSnapshot]) -> some View {
        let chosen = variables.first { $0.name == selection }
            ?? variables.first { $0.table != nil }
            ?? variables.first
        if let variable = chosen {
            if let table = variable.table {
                DataGridView(name: variable.name, table: table)
                    .id(variable.name)
            } else {
                ScrollView {
                    Text(verbatim: variable.repr)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }
        }
    }
}

// MARK: - Grille de données

/// Grille d'un tableau : tri par colonne, recherche, statistiques des colonnes
/// numériques et copie au format CSV.
struct DataGridView: View {
    let name: String
    let table: DataTable

    @ViewState private var query = ""
    @ViewState private var sortColumn: Int?
    @ViewState private var ascending = true
    @ViewState private var showStats = false

    private static let rowHeight: CGFloat = 22

    var body: some View {
        let order = visibleRows
        VStack(spacing: 0) {
            toolbar(shown: order.count)
            Divider()
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(Array(order.enumerated()), id: \.element) { position, row in
                            rowView(row, striped: position.isMultiple(of: 2))
                        }
                    } header: {
                        VStack(spacing: 0) {
                            header
                            if showStats { statsRow }
                        }
                    }
                }
            }
            if table.isTruncated {
                Divider()
                Text(L("variables.truncated \(table.rows.count) \(table.columns.count) \(table.totalRows) \(table.totalColumns)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            }
        }
    }

    /// Lignes affichées, dans l'ordre : recherche puis tri.
    private var visibleRows: [Int] {
        let base: [Int]
        if let column = sortColumn {
            base = table.sortedRowIndices(by: column, ascending: ascending)
        } else {
            base = Array(table.rows.indices)
        }
        guard !query.isEmpty else { return base }
        let matches = Set(table.rowIndices(matching: query))
        return base.filter { matches.contains($0) }
    }

    private func toolbar(shown: Int) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: name).fontWeight(.semibold)
            Text(verbatim: table.shapeText).font(.caption).foregroundStyle(.secondary)
            if !query.isEmpty {
                Text(L("variables.matches \(shown)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            TextField(L("variables.search"), text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(maxWidth: 180)
            Toggle(isOn: $showStats) { Image(systemName: "sum") }
                .toggleStyle(.button)
                .controlSize(.small)
                .help(L("variables.stats"))
                .disabled(!hasNumericColumn)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(table.csv(rows: visibleRows), forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help(L("variables.copyCSV"))
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private var hasNumericColumn: Bool {
        table.columns.indices.contains { table.kind(of: $0) == .number }
    }

    // MARK: Colonnes

    private var indexWidth: CGFloat? {
        guard let index = table.index else { return nil }
        let longest = index.prefix(200).map(\.count).max() ?? 1
        return Self.width(forCharacters: longest)
    }

    private var columnWidths: [CGFloat] {
        table.columns.indices.map { column in
            var longest = table.columns[column].count + 2
            for row in table.rows.prefix(200) where column < row.count {
                longest = max(longest, row[column].count)
            }
            return Self.width(forCharacters: longest)
        }
    }

    private static func width(forCharacters count: Int) -> CGFloat {
        min(max(CGFloat(count) * 7.4 + 16, 48), 280)
    }

    private var header: some View {
        let widths = columnWidths
        return HStack(spacing: 0) {
            if let width = indexWidth {
                Text(verbatim: "").frame(width: width)
            }
            ForEach(table.columns.indices, id: \.self) { column in
                Button {
                    if sortColumn == column {
                        if ascending { ascending = false } else { sortColumn = nil; ascending = true }
                    } else {
                        sortColumn = column
                        ascending = true
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: table.columns[column])
                            .fontWeight(.semibold)
                            .lineLimit(1)
                        if sortColumn == column {
                            Image(systemName: ascending ? "chevron.up" : "chevron.down")
                                .font(.caption2)
                        }
                    }
                    .frame(width: widths[column] - 8,
                           alignment: table.kind(of: column) == .number ? .trailing : .leading)
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("variables.sortHelp \(table.columns[column])"))
            }
        }
        .font(.system(size: 12))
        .frame(height: Self.rowHeight + 2)
        .background(Palette.editorChrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var statsRow: some View {
        let widths = columnWidths
        return HStack(alignment: .top, spacing: 0) {
            if let width = indexWidth {
                Text(verbatim: "Σ").foregroundStyle(.secondary).frame(width: width)
            }
            ForEach(table.columns.indices, id: \.self) { column in
                Group {
                    if let stats = table.stats(column: column) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(verbatim: "min \(Self.number(stats.min))")
                            Text(verbatim: "max \(Self.number(stats.max))")
                            Text(verbatim: "μ \(Self.number(stats.mean))")
                            if stats.missing > 0 {
                                Text(L("variables.missing \(stats.missing)"))
                                    .foregroundStyle(.orange)
                            }
                        }
                    } else {
                        Text(verbatim: "")
                    }
                }
                .lineLimit(1)
                .frame(width: widths[column] - 8, alignment: .trailing)
                .padding(.horizontal, 4)
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
        .background(Palette.editorChrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private func rowView(_ row: Int, striped: Bool) -> some View {
        let widths = columnWidths
        return HStack(spacing: 0) {
            if let width = indexWidth, let index = table.index, row < index.count {
                Text(verbatim: index[row])
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: width - 8, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            ForEach(table.columns.indices, id: \.self) { column in
                let value = table.cell(row, column)
                Text(verbatim: value.isEmpty ? "—" : value)
                    .foregroundStyle(value.isEmpty ? Color.secondary.opacity(0.6) : color(for: column))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: widths[column] - 8,
                           alignment: table.kind(of: column) == .number ? .trailing : .leading)
                    .padding(.horizontal, 4)
                    .help(value)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .textSelection(.enabled)
        .frame(height: Self.rowHeight)
        .background(striped ? Color.primary.opacity(0.035) : Color.clear)
    }

    private func color(for column: Int) -> Color {
        switch table.kind(of: column) {
        case .number: .primary
        case .bool: .purple
        case .date: .teal
        case .text: .primary
        }
    }

    private static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        return value.formatted(.number.precision(.significantDigits(1...6)))
    }
}
