import {readdirSync} from 'node:fs';
import {fileURLToPath, pathToFileURL} from 'node:url';

// 每组顺序执行；用例分组只分配 CI 总预算，不修改单个断言的等待时间。
export const uiSuites = {
  transfer: {
    tests: ['LibraryBackupTests'],
    screenshots: ['23-library-transfer_', '24-library-restore_', '25-transfer-inbox_']
  },
  core: {
    tests: ['DocumentLibraryTests', 'PageManagementTests', 'ProbeNavigationTests'],
    screenshots: ['01-input_', '02-pdf-empty_', '03-relaunch_', '01-document-created_', '02-document-saved_', '03-document-reopened_', '04-background-save-reopened_', '05-page-history-reopened_', '15-page-management_']
  },
  interaction: {
    tests: ['PagedInkTests', 'WorkspaceTests'],
    screenshots: ['06-paged-ink-reopened_', '07-workspace-home_', '08-workspace-floating-tools_', '09-workspace-sidebar_', '10-workspace-rotated_', '17-pencil-contact_', '18-workspace-focus_']
  },
  content: {
    tests: ['CanvasLayersTests', 'DrawingToolsTests', 'PDFNavigationRecoveryTests', 'PDFWorkspaceTests'],
    screenshots: ['11-pdf-ink-portable_', '12-canvas-layers_', '13-brush-lasso_', '14-pdf-pages-recovered_']
  },
  files: {
    tests: ['LibraryManagementTests'],
    screenshots: ['16-library-management_', '29-first-note_', '30-writing-guide_', '31-classroom-guide_', '32-guide-zh_']
  },
  writing: {
    tests: ['WritingBrushTests'],
    screenshots: ['19-writing-brushes_', '26-classroom-formula_']
  },
  studio: {
    tests: ['StudioTests'],
    screenshots: ['33-writing-window_', '34-lesson-audio_']
  },
  math: {
    tests: ['ClassroomMathTests'],
    screenshots: ['27-math-reading_', '28-math-plot_']
  },
  network: {
    tests: ['NoteNetworkTests'],
    screenshots: ['20-note-chooser_', '21-note-backlinks_', '22-note-network_']
  }
};

export function validateUISuites() {
  const actual = readdirSync(fileURLToPath(new URL('../../ios/UITests/', import.meta.url)))
    .filter(name => name.endsWith('Tests.swift')).map(name => name.replace(/\.swift$/, '')).sort();
  const selected = Object.values(uiSuites).flatMap(suite => suite.tests).sort();
  if (JSON.stringify(actual) !== JSON.stringify(selected)) throw new Error('Every UI test class must appear in exactly one CI suite');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  validateUISuites();
  const name = process.argv[2];
  if (name !== '--check') {
    if (!uiSuites[name]) throw new Error(`Unknown UI suite: ${name}`);
    console.log(uiSuites[name].tests.map(test => `-only-testing:XNotesUITests/${test}`).join('\n'));
  }
}
