#!/system/bin/sh
# =============================================================================
# dispatch.sh — 插件统一命令分发器
# -----------------------------------------------------------------------------
# 由各插件的 scripts/api.sh 在定义完 apply_profile()（以及可选的 ax_custom()、
# ax_status()）之后 source 引入，负责把 WebUI / action 按钮 / 开机服务传入的
# 动词路由到具体实现，并统一处理回滚、档位记忆与退出码。
#
# 支持的动词：
#   apply <profile>  应用指定档位
#   revert           依据日志回滚全部改动
#   current          输出当前生效档位（供 WebUI 高亮）
#   action           AxManager 操作按钮：应用上次档位或默认档位
#   reapply          开机自恢复：静默重新应用上次档位
#   status           输出 JSON 状态（由插件的 ax_status 提供）
#   其它             交给插件的 ax_custom 处理
#
# v3 变更：
#   · 切换档位前先回滚，但「同一档位重复应用」不再先清空再重写，
#     避免把用户已生效的配置无谓地推回原值再写一遍；
#   · 上一档位回滚不完整时中止本次应用（否则会留下半新半旧的状态）；
#   · 结果统一由 ax_finish 的三态决定，退出码与结果行一致。
# =============================================================================

AX_VERB="${1:-action}"
shift 2>/dev/null

# 未实现时的占位
ax_has_func() { type "$1" 2>/dev/null | grep -q function; }

_ax_apply() {
    _p="$1"
    if [ -z "$_p" ]; then
        ax_err "未指定档位"
        ax_result fail
        exit 1
    fi
    ax_check_privilege

    _cur=$(ax_profile_load)
    if [ -s "$AX_JOURNAL" ]; then
        if [ "$_cur" = "$_p" ]; then
            ax_info "档位未变化（$_p），在原基础上校准，不重复回滚"
        else
            ax_step "切换档位：先回滚 ${_cur:-上一档位} 的改动"
            if ! ax_revert_all; then
                ax_err "上一档位回滚未完成，已中止本次应用以避免状态混杂"
                ax_result partial
                exit 1
            fi
        fi
        AX_TOUCHED=0
        AX_FAILED=0
        AX_SKIPPED=0
    fi

    if ! apply_profile "$_p"; then
        ax_err "档位 $_p 不存在"
        ax_result fail
        exit 1
    fi
    ax_finish "$_p"
    exit $?
}

case "$AX_VERB" in
apply)
    ax_head "应用档位：$1"
    _ax_apply "$1"
    ;;

revert)
    ax_head "回滚全部改动"
    # 可选钩子：常驻守护类插件需要在回滚前先停掉后台循环，
    # 否则守护下一轮会立刻把刚还原的键重新写回去（v3.1）。
    if ax_has_func ax_before_revert; then ax_before_revert; fi
    if ax_revert_all; then
        ax_result ok
        exit 0
    fi
    ax_result partial
    exit 1
    ;;

current)
    ax_profile_load
    ;;

action)
    _p=$(ax_profile_load)
    [ -z "$_p" ] && _p="${AX_DEFAULT_PROFILE:-balanced}"
    ax_head "应用档位：$_p"
    _ax_apply "$_p"
    ;;

reapply)
    _p=$(ax_profile_load)
    [ -z "$_p" ] && exit 0
    # 开机自恢复：此时日志中记录的是重启前的值，直接重放档位即可，
    # 不做 revert（重启后系统已自行重置，revert 会写回过期的旧值）
    rm -f "$AX_JOURNAL" 2>/dev/null
    ax_check_privilege
    # 无档位插件（ui.apply=false）没有 apply_profile，直接跳过重放
    ax_has_func apply_profile || exit 0
    apply_profile "$_p" >/dev/null 2>&1
    ax_profile_save "$_p"
    ;;

status)
    if ax_has_func ax_status; then
        ax_status "$@"
    else
        ax_json_begin
        ax_json_kv profile "$(ax_profile_load)"
        ax_json_end
    fi
    ;;

*)
    # 优先交给插件自定义处理；未匹配时再按档位名尝试，
    # 这样 WebUI 的动作按钮可以直接复用 apply_profile 中已有的档位逻辑。
    #
    # 统一补足 ::result: 行：过去多数自定义动词只输出 ax_ok/ax_warn，
    # WebUI 拿不到三态结果，只能把「操作被拒绝」也显示成绿色成功。
    # 这里只在插件未自行输出 ::result: 时，按真实输出推导三态，
    # 不覆盖插件显式声明的结果，也不改变退出码语义。
    if ax_has_func ax_custom; then
        _ax_out="$AX_STATE/.custom.out"
        if ax_custom "$AX_VERB" "$@" >"$_ax_out" 2>&1; then
            cat "$_ax_out"
            if ! grep -q '^::result:' "$_ax_out"; then
                if grep -q '^✖' "$_ax_out" && ! grep -q '^✔' "$_ax_out"; then
                    ax_result fail
                elif grep -q '^✖' "$_ax_out"; then
                    ax_result partial
                else
                    ax_result ok
                fi
            fi
            rm -f "$_ax_out" 2>/dev/null
            exit 0
        fi
        cat "$_ax_out"
        rm -f "$_ax_out" 2>/dev/null
    fi
    if ax_has_func apply_profile && apply_profile "$AX_VERB"; then
        ax_finish "$AX_VERB"
        exit $?
    fi
    if ax_has_func ax_custom; then
        ax_err "未知指令：$AX_VERB"
    else
        ax_err "插件未实现 ax_custom()，无法处理指令：$AX_VERB"
    fi
    ax_result fail
    exit 1
    ;;
esac