# 功能说明
识别指定目录下的python 和 shell脚本，将脚本输出内容转变为prometheus metrics格式并提供metrics接口

# 使用说明

程序根据 YAML 配置定时执行 Shell / Python 脚本，并通过 `/metrics` 提供 Prometheus 指标。Python 脚本通过 `python` 执行，Shell 脚本通过 `sh` 执行。

程序使用命令行参数配置，**不读取 `LISTEN_PORT`、`SCRIPTS_PATH`、`INTERVAL` 环境变量**：

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--config` | `example/config.yaml` | 采集配置文件 |
| `--script-path` | `example` | 脚本所在目录 |
| `--web.listen-adderss` | `:8080` | HTTP 监听地址，拼写与当前程序一致 |

例如，准备 `/scripts/config.yaml`：

```yaml
shell: []
python:
  - name: host_racknum.py
    interval: 60s
    env: []
```

将对应脚本放到 `/scripts/host_racknum.py`，再启动：

```shell
./exporter \
  --config=/scripts/config.yaml \
  --script-path=/scripts \
  --web.listen-adderss=:9592
```

`interval` 为脚本执行间隔，使用 `60s`、`5m` 等 Go duration 格式，省略时默认为 `5m`。脚本向标准输出打印 Prometheus 格式指标，例如 `example_metric 1`。内置机架采集脚本还需要 `openpyxl` 和 Excel 数据文件，见下文。
# 镜像构建
```shell
docker build . -t shell-exporter:latest
```

运行时基础镜像为 `docker.m.daocloud.io/rockylinux:9`，使用 `dnf` 安装依赖，保留 `jq`、`telnet` 和 `openpyxl`，并安装英文 UTF-8 语言包。

Python 运行环境已从 Python 2 切换为 Python 3；通过 `python-unversioned-command` 提供 `python` 命令，兼容程序当前的脚本调用方式。挂载的 Python 脚本需兼容 Python 3，Python 2 专用语法和依赖需要同步迁移。

Go 构建复用已有的 `go.mod` / `go.sum`，不再重复执行 `go mod init`，并关闭 CGO。不再固定生成 ARM64 二进制，默认与镜像构建平台一致。如需 ARM64 镜像，可使用：

```shell
docker buildx build --platform linux/arm64 -t shell-exporter:latest --load .
```

跨架构构建需要构建环境支持目标架构执行（例如配置 QEMU），或使用对应架构的原生构建节点。

# 部署

## Helm 部署（推荐）

Chart 位于 [`helm_chart/`](helm_chart/)，包含 Deployment、脚本及采集配置 ConfigMap、Service 和可选的 ServiceMonitor。完整配置说明见 [Helm Chart README](helm_chart/README.md)。以下命令均在项目根目录执行。

### 1. 准备 Excel 数据

默认运行 `host_racknum.py`，每 60 秒读取一次 `rack-number.xlsx`。先在 release 所在命名空间创建数据 ConfigMap：

```shell
# 命名空间不存在时执行；monitorning 沿用原部署拼写，可自行替换
kubectl create namespace monitorning

kubectl create configmap rack-number.xlsx \
  -n monitorning \
  --from-file=rack-number.xlsx=/path/to/rack-number.xlsx
```

Chart 不创建或打包业务 Excel 文件。ConfigMap 必须包含名为 `rack-number.xlsx` 的文件键，默认挂载到 `/tmp`，并通过 `RACK_EXECL_PATH` 告知脚本。Excel 需存在 `Sheet1`，实际读取活动工作表，默认 B / G / M 列分别为 IP、数值机架号和机房信息；空单元格及不符合格式的数据可能导致原脚本采集失败。ConfigMap 数据大小上限约为 1 MiB。

### 2. 安装或升级

确保镜像已发布到集群可访问的仓库，再指定实际镜像地址和版本：

```shell
helm upgrade --install shell-exporter ./helm_chart \
  --namespace monitorning \
  --create-namespace \
  --set image.repository=your-registry/shell-exporter \
  --set-string image.tag=rocky9
```

默认 Service 端口为 **9592**，ServiceMonitor 抓取间隔为 **30s**。ServiceMonitor 默认开启，需要预先安装 Prometheus Operator CRD；没有该 CRD 时，在上述命令中增加 `--set serviceMonitor.enabled=false`。

ServiceMonitor 默认带有 `release: monitorning` 标签。如果 Prometheus 使用不同的选择标签，可通过 `serviceMonitor.additionalLabels` 修改，同时确认 Prometheus 允许选择该命名空间。

其他配置可通过 `-f my-values.yaml` 传入，例如镜像拉取 Secret、副本数、资源限制、调度规则和自定义脚本，详见 [`helm_chart/values.yaml`](helm_chart/values.yaml)。

### 3. 内置脚本与 files 目录

`helm_chart/files/host_racknum.py` **实际参与 Helm 安装，不只是保存文件**：

1. `templates/configmap.yaml` 使用 `.Files.Get "files/host_racknum.py"` 读取脚本。
2. 脚本内容写入 Chart 生成的 ConfigMap，与生成的 `config.yaml` 一起挂载到容器的 `/scripts`。
3. exporter 根据采集配置执行 `/scripts/host_racknum.py`。

`files/` 本身不是 Helm 自动部署的特殊目录，仅把新脚本放进该目录不会自动生效。当前模板只显式读取内置的 `host_racknum.py`；添加其他脚本应通过 values 的 `scripts` 配置提供，并在 `collectors` 中添加对应任务。

- `builtinScript.enabled=false`：不加载内置文件，需同步调整采集任务或提供同名自定义脚本。
- `scripts.host_racknum.py`：提供同名内容时，优先使用自定义内容，覆盖内置脚本。
- `excel.enabled=false`：关闭 Excel 挂载，但不会自动停用 Excel 采集任务；改用其他脚本时需同步更新 `collectors`。

例如，通过 `my-values.yaml` 部署不依赖 Excel 的 Shell 采集任务：

```yaml
serviceMonitor:
  enabled: false
excel:
  enabled: false
builtinScript:
  enabled: false
collectors:
  python: []
  shell:
    - name: demo.sh
      interval: 60s
      env: []
scripts:
  demo.sh: |
    #!/bin/sh
    printf 'shell_exporter_demo 1\n'
```

安装时在上述 Helm 命令中增加 `-f my-values.yaml` 即可。Chart 管理的脚本及采集配置更新后会触发 Pod 滚动更新；外部 Excel ConfigMap 不参与配置 checksum，替换文件后如需立即重新采集，可手动重启 Deployment。

### 4. 验证与卸载

```shell
helm lint ./helm_chart
helm template shell-exporter ./helm_chart -n monitorning

kubectl get pods -n monitorning -l app.kubernetes.io/instance=shell-exporter
kubectl logs -n monitorning -l app.kubernetes.io/instance=shell-exporter
kubectl port-forward -n monitorning svc/shell-exporter 9592:9592
# 在另一个终端执行
curl http://127.0.0.1:9592/metrics
```

`/metrics` 返回 HTTP 200 只表示 HTTP 服务可用，不代表脚本采集成功，应同时检查日志及预期指标。使用其他 release 名称、`fullnameOverride` 或端口时，请相应修改命令。

```shell
helm uninstall shell-exporter -n monitorning
```

卸载不会删除预先创建的 Excel 数据 ConfigMap。

## 原始 YAML 部署

`deploy/` 保留原始 YAML，可作为手动部署的参考，但未随 Helm Chart 同步修正。直接使用前需补齐采集 `config.yaml`、挂载和命令行启动参数，并准备 Excel 数据 ConfigMap；旧 Deployment 中的端口等环境变量不会被当前程序读取。ServiceMonitor 同样依赖 Prometheus Operator CRD，Service 中的旧 `spec.ipFamily` 字段需移除或按目标集群 API 调整。

完成上述调整后再执行：

```shell
kubectl apply -f deploy/
```

Helm 不会自动接管或删除旧 YAML 创建的资源，迁移时请核对旧工作负载和监控目标，避免重复采集。
