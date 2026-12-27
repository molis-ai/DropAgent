# 模块：Pasteboard

包：`MolisDropPasteboard`

## 做什么

按一条 Item 的 kind / parts，往系统 Pasteboard 填多种 UTI，供拖出和复制。默认复制：不从 Shelf 删除。

历史和自动暂存文件默认关闭，分开授权。输入模型密钥期间暂停观察，恢复后只处理新的复制事件。按用户选项保留最近 10 条剪贴板历史。系统剪贴板与本 App 复制过的字 / 图 / 从架子复制走的条目，落在 `Clipboard/`，不去架子。单独启用自动暂存后，复制的本地文件由 App 经 Ingest 加入材料，不进这段历史。点开只看；「放到架子」由 App 走 Ingest。隐蔽 / 自动生成 / 临时类型不记。历史里的文件只记路径。

文字历史最多 256 KiB，图片最多 8 MiB。超限不收录截断版本，提示仍可直接粘贴。只在剪贴板序号变化时检查内容，启动和重新开启时不读取已有材料。自动暂存后再粘贴同一批文件，复用对应的架子条目。多选历史复制时，纯文字按当前目录顺序以空行分隔，混合格式交付独立文件。文件不全或图像损坏时停止整组复制、拖出，保留原剪贴板。

复制前整组检查文件是否可用。包含失败且无产物的多选结果时，不能从可用项起拖带走不完整的一组，单独选中可用项仍可取走。大文件保留文件交付，限制额外嵌入的文本或图片数据。拖出打包和同名文件使用按次独立目录，不能覆盖正在被接收的副本。选中一个或多个结果可通过 `saveResults` 另存到用户选择的文件夹，遇重名自动编号。诊断使用专用剪贴板和拖放板。正常运行仅跟踪外部拖放板的变化，不清空外部来源。

独立根运行时，临时交付目录也留在 `MOLIS_DROP_ROOT` 内，避免 macOS 忽略 TMPDIR 时落进日常缓存。拒绝把中转根当作链接使用。日常运行在实际打包时按天触发一次低优先级检查，仅清除本工具临时目录里两天以前的 UUID 文件夹。整组先检查可用性。打包遇错时回收这一组已经分配且未交给接收方的目录。

## 不做什么

不按「微信 / Cursor / Notion」产品名写分支。不写回原件。多选时按选择里每条的文件一起交出；单条仍带该条的多种 UTI。不自动按目标 App 的发送按钮。

## Public

```text
export(item: Item) -> NSDraggingItem  // 或等价的 pasteboard writer
copy(item: Item)
promisedUTIs(for item: Item) -> [UTI]
ClipHistoryStore.record / remove / records
itemProvider(forClip:imageURL:)
```

## 形态表（与需求第 11 节一致）

| kind | 必带 | 尽量带 |
|------|------|--------|
| pdf / folder / 文件 | file URL | — |
| markdown / clip / 总结产出 | file URL + utf8 text | — |
| image | file URL + png | — |
| url | public.url + 文本 URL | — |
| web | 文件夹（url + 有则 md + 有则 png） | 文本优先 md；图目标给 png |

接不住：系统弹回，本模块不弹自定义错窗。

## 调用谁

只读 Item 值。不调用 Shelf.remove。
