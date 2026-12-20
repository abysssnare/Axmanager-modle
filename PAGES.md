# GitHub Pages 部署说明

静态站点位于 `docs/`，不依赖构建工具、不依赖 Jekyll、不需要 npm。

```
docs/
├── index.html          完整静态页面（47 个插件已写入 HTML，无 JS 也能阅读）
├── assets/
│   ├── style.css       设计系统：纸色 / 墨色 / 细线 / 衬线大字
│   ├── app.js          搜索、分类筛选、日夜切换、阅读进度、滚动显现
│   ├── data.js         从 plugin.json 生成的原始数据（备份，可按此重建索引）
│   ├── kuaishou-qr.png 快手创作者二维码
│   └── favicon.svg
└── .nojekyll           跳过 Jekyll 处理
```

## 部署

1. 把 `docs/` 提交并推送到 `main`（默认分支）。
2. 仓库 → **Settings** → **Pages**。
3. **Build and deployment** → Source 选 **Deploy from a branch**。
4. Branch 选 `main`，目录选 `/docs`，保存。
5. 等待 Actions 完成后访问 `https://<用户名>.github.io/<仓库名>/`，本仓库即
   `https://abysssnare.github.io/Axmanager-modle/`。

无需修改任何路径：CSS / JS / 图标都用相对路径 `assets/...`，适配项目 Pages 的子路径前缀。

## 更新插件索引

索引直接写在 `index.html` 里（利于 SEO 与无 JS 访问）。新增插件或升级版本后运行：

```bash
node tools/gen-readme.mjs
node tools/gen-docs.mjs
```

两者都会从 `repo.json` 与 `plugins/*/plugin.json` 读取单一数据源，自动同步数量、
分类、版本、下载链接与社区入口，不需要手工补行。

下载链接统一指向 Releases：
`https://github.com/abysssnare/Axmanager-modle/releases/download/v2.4.0/<plugin_id>.zip`
