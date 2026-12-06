# forma3d-lite

Forma-3D 思路的最小可用实现：一个不依赖第三方库的 Node 进程，用参数化网格 +
零 GPU 软渲染，为模型提供「生成 / 改网格 → 导出 → 四视角自检」闭环。

## 为什么是独立进程

主程序（Flutter / Dart）不引入 3D 引擎、图像库或原生依赖；服务通过一次性
JSON 请求或 MCP 行协议调用，产物落在调用方指定的 `out_dir`。

## 用法

```bash
# 一次性调用
node forma3d.mjs --request '{
  "tool":"forma3d_generate",
  "prompt":"一个带中心孔的齿轮",
  "out_dir":"/tmp/forma3d",
  "name":"gear"
}'

# MCP（行分隔 JSON-RPC）：initialize / tools/list / tools/call
node forma3d.mjs --mcp
```

工具：

- `forma3d_generate`：`prompt`、`out_dir`，可选 `name`、`template`
- `forma3d_transform`：`source`（必须在 `out_dir` 内）、`scale`、`rotate_y`、
  `translate`、`out_dir`、`name`

每次调用产出：

- `<name>.obj`、`<name>.stl`
- `<name>_front|right|back|left.png`（512×512）
- `<name>.json`（统计、四视角覆盖率、自检结果）

## 能力边界

- `forma3d_generate` 是**参数化模板**：花瓶、杯子、齿轮、桌子、椅子、房子、
  球、环、圆柱、立方体。它不理解任意文本里的复杂结构，也不是神经生成。
- `forma3d_transform` 只对已有 OBJ 做缩放/绕 Y 旋转/平移，不做拓扑编辑、
  布尔或倒角。
- 自检检查水密（每条边恰好两个面）、退化体积、四视角像素覆盖率；不会把
  非水密网格标成通过。
- 四视角是正交前/右/后/左，不是照片级渲染；用于快速发现破面、朝向和比例问题。

需要任意文本到复杂拓扑时，应接入真正的生成模型；本服务只保证上述可验证闭环。
