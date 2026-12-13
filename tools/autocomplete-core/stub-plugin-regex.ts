// 插件补全提供者(iOS 没有插件)用到的正则库，不会被调用，占位即可
export class RegExpParser { parsePattern(): never { throw new Error("plugins unsupported on iOS"); } }
export const RE2JS = { compile(): never { throw new Error("plugins unsupported on iOS"); } };
export type AST = unknown;
