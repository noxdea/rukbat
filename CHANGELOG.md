# Changelog

## Unreleased

- Press **Redo** without freezing the window. The button never came back; the keys worked.
- Add a sheet when a sheet already has the next number, such as after **Sheet1** was removed. The window froze.
- Put a completed function name into the cell that is being edited, and continue typing after it. The cell kept the unfinished name, and in the formula bar the caret stayed inside the name.
- Show **Sort ↓** when the next sort is descending.
- Show the filtered rows again after rows or columns are inserted or deleted, or a sheet is added, as sorting does. The filter went on hiding rows by their old numbers.
- Use conditional formats in `Workbook#presentation_at`, and change cells with `Workbook#set` and `Workbook#clear`, when the sheet is a Symbol or the coordinates are Strings, which the other methods accept.
- Insert rows and columns when a formula refers to a whole column or row, such as `A1:A1048576`. This raised `NoMethodError` and left the sheet half changed. Requires Furud 0.2.3.

## 0.4.3 — 2026-12-28

- Open and save XLSX workbooks with `rukbat book.xlsx` or `Rukbat::XLSXFile`: all sheets, formulas, number formats, named ranges, and print areas. Fonts, column widths, charts, and the rest of the file stay as they were. **Export XLSX** writes a copy of any workbook.
- Save a workbook to the file it was opened from after writing it to another one, which was refused.
- Calculate `SHEET`, `SHEETS`, and `INDIRECT` with the sheets of the workbook. `SHEET` and `SHEETS` returned `#N/A`.

## 0.4.2 — 2026-12-28

- Undo and redo an edit of a large sheet, or refuse an invalid value in it, about 15 times as fast. In a sheet of 100,000 cells, an undo took 4 seconds.
- Open a large sheet in about a third less time, and one without formulas in a fifth less again.
- Align numbers to the right in the grid and in PDF files unless the cell has its own alignment.
- Apply the **Align** setting in the grid, which drew every cell left-aligned.
- Center row and column headings, and give unformatted cells the same padding as formatted ones.

## 0.4.1 — 2026-12-24

- Require Furud 0.2, whose changelog lists the formula results that change.
- Start typing to replace the selected cell, and commit with Enter, Tab, or an arrow key to move to the next one. The first cell is selected when the window opens.
- Continue numbers, dates, weekdays, months, quarters, and numbered text with the fill handle instead of repeating them. A drag is now one undo step.
- Show text in desktop windows, which were drawn without any.
- Stop Enter from reopening the cell it has just committed, and apply the formula bar with Enter.
- Keep the selected cell visible when moving through the grid, and keep long text inside its cell.
- Require Zaniah 0.12, where text typed into a field keeps its order.
- Copy, cut, and paste cell ranges in the grid, exchange them with other programs as tab-separated text, and clear a selection with Delete or Backspace.
- Rename sheets with `Workbook#rename_sheet` or the grid, updating formulas, named ranges, and sheet settings.
- Recalculate formulas that read a cell after it is cleared; they kept the old value until another edit.
- Save spilled array results to CSV/TSV and include them in PDF extents, and leave out rows and columns that have been cleared.
- Shrink named ranges, conditional rules, input rules, and print areas correctly when a deletion overlaps their start.
- Drop stale results from range summaries after rows or columns with spilled values are deleted.
- Allow removing a sheet that only its own formulas reference, and return the name from `add_sheet` as documented.
- Read numbers such as `5.` from CSV on Ruby 3.2 and 3.3 instead of failing.
- Keep cells unchanged when the caller later modifies a string it passed in.
- Treat `1` and `1.0` as equal when removing duplicate rows.
- Undo, redo, reject invalid input, and import constant data faster.

## 0.4.0 — 2026-09-24

- Export spreadsheet pages through Zaniah vector recording and Okab PDF drawing while preserving pagination, formatting, and searchable text.

## 0.3.0 — 2026-09-24

- Add range-based whole-number input validation with undo support.
- Add static pivot tables with sum and count aggregation.

## 0.2.0 — 2026-09-24

- Add donut, scatter, area, stacked-area, and stacked-bar chart options.

## 0.1.0 — 2026-09-23

- Initial release.
