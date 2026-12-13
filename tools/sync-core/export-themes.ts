// 把桌面版内置终端主题和界面主题导出成 JSON，给 iOS 用(和设置里同步过来的 id 对应)
import { TERMINAL_THEMES } from '../infrastructure/config/terminalThemes';
import { DARK_UI_THEMES, LIGHT_UI_THEMES } from '../infrastructure/config/uiThemes';
import * as fs from 'node:fs';
import * as path from 'node:path';
const out = TERMINAL_THEMES.map((t) => ({ id: t.id, name: t.name, type: t.type, colors: t.colors }));
fs.writeFileSync(process.argv[2], JSON.stringify(out));
console.log(`themes: ${out.length}`);
const ui = {
  dark: DARK_UI_THEMES.map((t: any) => ({ id: t.id, name: t.name, tokens: t.tokens })),
  light: LIGHT_UI_THEMES.map((t: any) => ({ id: t.id, name: t.name, tokens: t.tokens })),
};
fs.writeFileSync(path.join(path.dirname(process.argv[2]), 'ui-themes.json'), JSON.stringify(ui));
console.log(`ui themes: ${ui.dark.length} dark, ${ui.light.length} light`);
