只按源码静态查看、只统计 nn.Parameter，HoloMotion Transformer-MoE motion
tracking 训练模型参数总量为：

78,129,661

拆分为：

| 部分 | 参数量 |
|---|---:|
| Actor core ReferenceRoutedGroupedMoETransformerPolicy | 63,386,079 |
| Actor action noise log_std | 29 |
| Critic MLP | 14,743,553 |
| 合计 | 78,129,661 |

EmpiricalNormalization 和 MoE routing stats 是 buffer，不计入 nn.Parameter。

配置依据

训练入口绑定 TF-MoE：holomotion/config/training/motion_tracking/
train_g1_29dof_motion_tracking_tf-moe.yaml:3

- /algo: ppo_tf
- /robot: unitree/G1/29dof/29dof_training_isaaclab
- /env/observations: motion_tracking/obs_motion_tracking_tf-moe
- /modules: motion_tracking/motion_tracking_tf-moe

Actor/critic 配置：holomotion/config/modules/motion_tracking/
motion_tracking_tf-moe.yaml:3

actor:
  type: ReferenceRoutedGroupedMoETransformerPolicy
  num_fine_experts: 16
  num_shared_experts: 1
  d_model: 512
  n_heads: 8
  n_kv_heads: 4
  n_layers: 3
  ff_mult: 2.0
  ff_mult_dense: 4
critic:
  type: MLP
  hidden_dims: [2048, 2048, 2048, 2048]

机器人维度：holomotion/config/robot/unitree/
G1/29dof/29dof_training_isaaclab.yaml:6

dof_obs_size: 29
actions_dim: 29
num_bodies: 30

维度推导

Actor obs schema 来自 holomotion/config/modules/motion_tracking/
motion_tracking_tf-moe.yaml:51。当前帧 39 + 93 = 132，未来帧 10 * 39 = 390，所
以 actor flat input dim 为 522。其中 actor_ref_* 被 router 使用：当前 ref 39 +
未来 ref 390 = 429。

Critic schema 来自 holomotion/config/modules/motion_tracking/
motion_tracking_tf-moe.yaml:100。当前项合计 596，未来项 10 * 45 = 450，所以
critic input dim 为 1,046。

Assembler 展平依据：holomotion/src/modules/agent_modules.py:120

return tensor.reshape(b, t * d)
output_dim += flat.shape[-1]

Actor 逐项参数

| Actor 组件 | 公式 | 参数量 |
|---|---:|---:|
| obs embed | (522*2048+2048) + (2048*512+512) | 2,120,192 |
| router obs embed | (429*2048+2048) + (2048*512+512) | 1,929,728 |
| dense transformer layer 0 | attention 790,656 + RMSNorm 1,024 + dense MLP 3,150,336 | 3,942,016 |
| MoE layer 1 | attention 790,656 + RMSNorm 1,024 + router 8,192 + fine experts 25,165,824 + shared expert 1,575,424 | 27,541,120 |
| MoE layer 2 | 同上 | 27,541,120 |
| final RMSNorm | 512 | 512 |
| action head | (512*512+512) + (512*29+29) | 277,533 |
| aux heads | 512->6, 512->2, 512->10, 512->24, 512->24 | 33,858 |
| Actor core 合计 |  | 63,386,079 |
| PPO log_std | 29 | 29 |

源码摘录：actor embed/layers/head/aux 在 holomotion/src/modules/
network_modules.py:676

self.obs_embed = nn.Sequential(nn.Linear(obs_in, ...), ..., nn.Linear(...))
self.layers = nn.ModuleList()
self.norm_f = RMSNorm(self.d_model)
self.action_mu_head = nn.Sequential(nn.Linear(...), ..., nn.Linear(...))
self.aux_vel_head = nn.Linear(self.d_model, 6)

Reference router embed 在 holomotion/src/modules/network_modules.py:2179

self.router_obs_embed = nn.Sequential(
    nn.Linear(self.router_input_dim, self.router_embed_mlp_hidden),
    nn.SiLU(),
    nn.Linear(self.router_embed_mlp_hidden, self.d_model),
)

MoE 专家参数在 holomotion/src/modules/network_modules.py:3969

self.router = nn.Linear(d_model, num_fine_experts, bias=False)
self.gate_up_proj = nn.Parameter(torch.empty(num_fine_experts, self.d_model, 2
* self.intermediate_dim))
self.down_proj = nn.Parameter(torch.empty(num_fine_experts,
self.intermediate_dim, self.d_model))
self.shared_experts = DeepseekV3MLP(...)

Attention/MLP/RMSNorm 参数在 holomotion/src/modules/network_modules.py:4731 和
holomotion/src/modules/network_modules.py:4660

self.q_proj = nn.Linear(..., bias=False)
self.kv_proj = nn.Linear(..., bias=False)
self.o_proj = nn.Linear(..., bias=False)
self.gate_proj = nn.Linear(d_model, n_heads, bias=False)
self.gate_up_proj = nn.Linear(..., bias=True)
self.down_proj = nn.Linear(..., bias=True)
self.weight = nn.Parameter(torch.ones(dim))

Critic 逐项参数

| Critic 组件 | 公式 | 参数量 |
|---|---:|---:|
| Linear 1046 -> 2048 + RMSNorm | 1046*2048+2048 + 2048 | 2,146,304 |
| 3 个 Linear 2048 -> 2048 + RMSNorm | 3 * (2048*2048+2048+2048) | 12,595,200 |
| output head 2048 -> 1 | 2048*1+1 | 2,049 |
| Critic 合计 |  | 14,743,553 |

Critic MLP 源码：holomotion/src/modules/network_modules.py:267

for h in hidden_dims:
    layers.append(nn.Linear(prev, h_i))
    layers.append(_make_norm(...))
self.output_head = nn.Linear(prev, self.output_dim)

已完成目标审计：报告为中文、所有计数为整数加总、每个计入或排除的模型部分都有源
码路径和精确摘录；未运行训练环境。Goal 用时：363 秒。
