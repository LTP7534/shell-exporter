# shell-exporter Helm Chart

基于 `deploy/` 下的 Deployment、ConfigMap、Service 和 ServiceMonitor 整理。Chart 资源使用 Helm release 名称和命名空间，不会覆盖原来的部署文件，也不会自动接管已存在的旧资源。

## 目录

```text
helm_chart/
├── Chart.yaml
├── values.yaml
├── files/
│   └── host_racknum.py
└── templates/
    ├── _helpers.tpl
    ├── configmap.yaml
    ├── deployment.yaml
    ├── service.yaml
    ├── servicemonitor.yaml
    └── NOTES.txt
```

## 安装前准备

- Helm 3 和可用的 Kubernetes 集群。
- 节点能够获取 `shell-exporter:latest`，或通过 values 指定可拉取的镜像仓库和版本。镜像需包含 `/usr/share/app/exporter`、`sh`、`python`（Python 3）及 `openpyxl`；本项目 Dockerfile 提供这些依赖。
- 默认启用 ServiceMonitor，需要预先安装 Prometheus Operator 的 `monitoring.coreos.com/v1` CRD；没有该 CRD 时请关闭此功能。
- 默认采集机架 Excel，需要先创建数据 ConfigMap。

以下命令在项目根目录执行。`monitorning` 沿用原部署的命名空间拼写，可替换为自己的命名空间。

### 准备 Excel 数据

```shell
# 仅在命名空间尚不存在时执行
kubectl create namespace monitorning

kubectl create configmap rack-number.xlsx \
  --namespace monitorning \
  --from-file=rack-number.xlsx=/path/to/rack-number.xlsx
```

Excel 通过 Kubernetes ConfigMap 的 `binaryData` 挂载，不由 Chart 管理。ConfigMap 必须与 release 位于同一命名空间，文件键名必须是 `rack-number.xlsx`。ConfigMap 数据有约 1 MiB 的大小限制，较大的文件不适合此挂载方案。

内置 `host_racknum.py` 保留原 `deploy/` 中的脚本逻辑，并不修复或扩展其数据处理行为。默认要求：

- 工作簿存在 `Sheet1`，实际遍历的是当前活动工作表。
- B 列是字符串 IP，可用 `;` 分隔；仅采集以 `10.` 开头的匹配项。
- G 列是能够输出为数值指标的机架号。
- M 列是字符串机房信息，取 `/` 之前的部分作为 `cluster_idc`。
- 脚本遍历所有行，空值和格式不正确的单元格可能导致采集失败，需自行检查数据或覆盖脚本。

## 安装和升级

```shell
helm upgrade --install shell-exporter ./helm_chart \
  --namespace monitorning \
  --create-namespace \
  --set image.repository=your-registry/shell-exporter \
  --set-string image.tag=rocky9
```

如果集群没有 Prometheus Operator，在上述命令增加：

```shell
--set serviceMonitor.enabled=false
```

如 Prometheus 使用不同的 release 标签选择 ServiceMonitor，可设置：

```shell
--set serviceMonitor.additionalLabels.release=kube-prometheus-stack
```

同时确认 Prometheus 的 `serviceMonitorNamespaceSelector` 允许选择本命名空间。Chart 不安装 Prometheus Operator，也不修改 Prometheus 配置。

后续通过 `-f my-values.yaml` 传入自定义配置，并使用相同的 `helm upgrade --install` 命令升级。

## 默认配置

| 配置项 | 默认值 | 说明 |
| --- | --- | --- |
| `replicaCount` | `1` | Deployment 副本数 |
| `image.repository` | `shell-exporter` | 镜像仓库 |
| `image.tag` | `latest` | 镜像标签 |
| `image.pullPolicy` | `IfNotPresent` | 拉取策略 |
| `imagePullSecrets` | `[]` | Kubernetes 镜像拉取 Secret 列表 |
| `nameOverride` / `fullnameOverride` | `""` | 覆盖 Chart 名称 / 资源全名 |
| `service.type` | `ClusterIP` | Service 类型 |
| `service.port` | `9592` | 同时用于应用监听端口和 Service 端口 |
| `service.annotations` | `kubernetes.io/component: monitorning` | Service 注解 |
| `service.labels` | `release: monitorning` | Service 附加标签 |
| `serviceMonitor.enabled` | `true` | 是否创建 ServiceMonitor |
| `serviceMonitor.additionalLabels` | `release: monitorning` | Prometheus 选择此资源的标签 |
| `serviceMonitor.interval` | `30s` | Prometheus 抓取间隔，与脚本执行间隔不同 |
| `serviceMonitor.scrapeTimeout` | `""` | 不设置时使用 Prometheus 默认值 |
| `serviceMonitor.scheme` / `path` | `http` / `/metrics` | 抓取协议及路径 |
| `builtinScript.enabled` | `true` | 加入内置 `host_racknum.py` |
| `scripts` | `{}` | 自定义脚本文件内容；同名可覆盖内置脚本 |
| `collectors` | Python `host_racknum.py`，间隔 `60s` | 应用的采集任务配置 |
| `excel.enabled` | `true` | 是否挂载外部 Excel ConfigMap |
| `excel.existingConfigMap` | `rack-number.xlsx` | 已存在的 Excel 数据 ConfigMap |
| `excel.mountPath` | `/tmp` | Excel 挂载目录，同时设置 `RACK_EXECL_PATH` |
| `extraEnv` | `[]` | 容器额外环境变量，支持 `valueFrom` |
| `resources` | `{}` | 容器 requests / limits |
| `podAnnotations` | `{}` | Pod 附加注解 |
| `podSecurityContext` / `securityContext` | `{}` | Pod / 容器安全上下文 |
| `nodeSelector` / `affinity` / `tolerations` | `{}` / `{}` / `[]` | Pod 调度配置 |
| `livenessProbe` / `readinessProbe` | HTTP `/metrics` | 健康检查，设为 `{}` 可关闭对应探针 |

Chart 的标准标签优先于附加标签，避免覆盖 selector。`checksum/config` 注解由 Chart 管理，请勿自行设置。

### 启动配置说明

当前 Go 程序不读取旧 Deployment 的 `LISTEN_PORT`、`SCRIPTS_PATH`、`INTERVAL` 环境变量。Chart 使用真实的命令行参数启动，并生成采集配置：

```text
/usr/share/app/exporter \
  --config=/scripts/config.yaml \
  --script-path=/scripts \
  --web.listen-adderss=:9592
```

`web.listen-adderss` 的拼写与当前程序保持一致。执行路径通过 `command` 显式指定，不依赖镜像使用 CMD 还是 ENTRYPOINT。

`collectors` 被写入 ConfigMap 的 `config.yaml`，支持 `shell` 和 `python` 两类任务；`interval` 使用 Go duration 格式，例如 `60s`、`5m`，不能写成 `60`。脚本文件名必须与内置脚本或 `scripts` 中的键对应，否则 Helm 渲染会报错。脚本名只允许字母、数字、下划线、点和连字符，不能包含子目录，且 `config.yaml` 是保留文件名。

脚本和配置挂载到只读 `/scripts`，通过 `sh` / `python` 解释器执行，无需执行权限。需要输出文件的自定义脚本应写入其他可写目录。

### 使用自定义脚本，不依赖 Excel

创建 `my-values.yaml`：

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

安装或升级：

```shell
helm upgrade --install shell-exporter ./helm_chart \
  --namespace monitorning --create-namespace \
  -f my-values.yaml
```

仅关闭 Excel 挂载不会自动停用原来的 Excel 采集任务。切换到其他脚本时，需像上例一样同步替换 `collectors`；列表按 Helm values 规则整体替换。

也可以从本地文件设置脚本内容：

```shell
helm upgrade --install shell-exporter ./helm_chart \
  --namespace monitorning --create-namespace \
  -f my-values.yaml \
  --set-file 'scripts.demo\.sh=./demo.sh'
```

Python 自定义脚本需兼容 Python 3，新增第三方库需自行打入镜像。脚本只向标准输出打印 Prometheus 格式指标，错误和调试输出可能被应用过滤。

Chart 管理的脚本或采集配置变更会更新 checksum 并触发 Pod 滚动更新。外部 Excel ConfigMap 不参与 checksum；替换 Excel 后可显式执行：

```shell
kubectl rollout restart deployment/shell-exporter -n monitorning
```

上例使用默认 release 名称；如使用其他 release 或 `fullnameOverride`，请替换 Deployment 名称。外部 ConfigMap 不随 Helm 卸载删除。

## 验证

```shell
helm lint ./helm_chart
helm template shell-exporter ./helm_chart -n monitorning
helm template shell-exporter ./helm_chart -n monitorning -f my-values.yaml

kubectl get pods -n monitorning -l app.kubernetes.io/instance=shell-exporter
kubectl logs -n monitorning -l app.kubernetes.io/instance=shell-exporter
kubectl port-forward -n monitorning svc/shell-exporter 9592:9592
# 在另一个终端执行
curl http://127.0.0.1:9592/metrics
```

自定义端口后，port-forward 的右侧端口也需相应调整。健康检查只确认 HTTP 服务可访问，不代表脚本采集成功；请检查日志和返回的实际指标。Excel 文件问题或脚本失败时，服务仍可能返回 HTTP 200。

## 卸载

```shell
helm uninstall shell-exporter -n monitorning
```

迁移旧 `deploy/` 资源时，请先核对旧服务的使用者及采集目标，再决定切换和清理方式，Chart 不会自动删除旧资源。
