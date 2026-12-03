# 伙伴故事补绘

当前 27 部故事的离线制作原件位于 `beats/`。每部由透明姿势图集和同名 JSON 组成，记录五段动作的先后次序、逐姿曝光、支撑点、独立校准的面部纹理和独立道具效果。原件用于编译，App 读取无损 WebP 和播放清单。旧角色条带、`samples/` 和 56 格历史补绘继续用于参考和兼容验证。

用独立虚拟环境安装 `scripts/story_motion/requirements.txt` 后，在项目根目录运行：

```sh
python scripts/compile-partner-stories.py --evidence /absolute/path/to/evidence --video
```

`--video` 需要 ffmpeg。每个故事有 240 拍，24fps，每 48 拍进入下一动作。正式导出在同卷暂存目录生成全部 27 部 WebP、12 个首行 intro 和播放清单。校验通过后一次交换资源目录。证据目录包含每段的独立姿势、动作交接、首尾接缝、五行分镜和可选的两圈预览。使用 `--output-dir` 可以单独编译候选资源。

历史 `encode-partner-motion.py` / `prop_motion.py` 为旧资产编码路线，不用于重新生成当前故事。

历史补绘的头高标注保存在 `head-annotations.json`，附原件 SHA-256、每格两点、支撑／接触／腾空锚点和源图修补轮廓。修改原图后必须重新标注；编译器拒绝哈希过期数据。全量导出还会回读磁盘精确核验 27 个 active 图集、12 个 intro、曝光表与首格像素。逐格检查解码 WebP 的不透明边缘和孤立底色。大多数故事从实际曝光中匹配面部纹理并测量轮廓与落脚点。弹簧回车键用跨姿共享的发顶轮廓和键座实宽校准，键座中心与地面在各帧保持固定。9 个退役资产不进入 active 清单，原文件保留。

素材工具验证：

```sh
python Tests/PartnerStoryCalibrationTests.py
```

上述命令在安装了素材工具依赖的隔离虚拟环境执行，覆盖 56 格实际源 alpha 的变换边界、解剖头高、支撑点、无效构图拒绝、道具去重及损坏落盘资源拒绝。
