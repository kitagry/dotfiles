function kube-ctx-sync --description "split kube contexts into \$KUBE_CTX_DIR/<alias>.yaml and generate wrapper completions"
    # usage:
    #   kube-ctx-sync [alias=]<context> ...   add / refresh the given contexts
    #   kube-ctx-sync                         refresh every context already split
    #   kube-ctx-sync --rm <alias> ...        remove split kubeconfig + completions
    #   kube-ctx-sync --list                  show alias -> context
    set -l dir $KUBE_CTX_DIR
    set -l comp_dir $dir/completions
    set -l bin_dir $dir/bin

    switch "$argv[1]"
        case -h --help
            echo "usage:"
            echo "  kube-ctx-sync [alias=]<context> ...   add / refresh the given contexts"
            echo "  kube-ctx-sync                         refresh every context already split"
            echo "  kube-ctx-sync --rm <alias> ...        remove split kubeconfig + completions"
            echo "  kube-ctx-sync --list                  show alias -> context"
            return 0
        case --list
            for cfg in $dir/*.yaml
                set -l alias (path basename $cfg | path change-extension '')
                printf '%s\t%s\n' $alias (__kube_ctx_sync_context_of $cfg)
            end
            return 0
        case --rm
            for alias in $argv[2..]
                rm -fv $dir/$alias.yaml $dir/$alias.env
                # Per-command paths, not `$alias-*`: that glob would also eat the files of
                # another alias that merely starts with "<alias>-" (e.g. foo vs foo-x).
                # -kubectl-ro: the read-only wrapper's name before it became <alias>-kubectl
                for name in $alias-$KUBE_CTX_CMDS $alias-kubectl-write $alias-kubectl-ro
                    rm -fv $comp_dir/$name.fish $bin_dir/$name
                end
            end
            return 0
    end

    if not type -q kubectl
        echo "kube-ctx-sync: kubectl not found" >&2
        return 1
    end

    mkdir -p $comp_dir $bin_dir
    chmod 700 $dir

    # Build the alias=context list: explicit args, or re-derive from existing files.
    set -l specs $argv
    if test (count $specs) -eq 0
        for cfg in $dir/*.yaml
            set -l alias (path basename $cfg | path change-extension '')
            set -a specs "$alias="(__kube_ctx_sync_context_of $cfg | string collect)
        end
        if test (count $specs) -eq 0
            echo "kube-ctx-sync: nothing to sync. usage: kube-ctx-sync [alias=]<context> ..." >&2
            echo "available contexts:" >&2
            kubectl config get-contexts -o name | sed 's/^/  /' >&2
            return 1
        end
    end

    set -l failed 0
    for spec in $specs
        set -l alias (string split -m1 = $spec)[1]
        set -l ctx (string split -m1 = $spec)[-1]
        # The alias becomes a fish function name and a sed replacement, keep it boring.
        if not string match -qr '^[A-Za-z0-9_-]+$' $alias
            echo "kube-ctx-sync: alias '$alias' must match [A-Za-z0-9_-]+ (use alias=context to rename)" >&2
            set failed 1
            continue
        end

        set -l cfg $dir/$alias.yaml
        # --minify keeps only this context (and sets it as current-context inside the file),
        # --flatten inlines cert files so the result is self-contained.
        if not kubectl config view --minify --flatten --context $ctx >$cfg.tmp 2>/dev/null
            echo "kube-ctx-sync: context '$ctx' not found in kubeconfig" >&2
            rm -f $cfg.tmp
            set failed 1
            continue
        end
        chmod 600 $cfg.tmp
        mv $cfg.tmp $cfg
        echo "$alias -> $ctx"

        # Renamed: the read-only wrapper is <alias>-kubectl now.
        rm -f $bin_dir/$alias-kubectl-ro $comp_dir/$alias-kubectl-ro.fish
        for cmd in $KUBE_CTX_CMDS
            type -q $cmd; or continue
            if test $cmd != kubectl
                __kube_ctx_sync_install $alias $alias-$cmd $cmd $cmd
                continue
            end
            # <alias>-kubectl runs only read-only commands (see kubectl-ro), so an agent can be
            # allowed to run it without asking; writes go through <alias>-kubectl-write.
            __kube_ctx_sync_install $alias $alias-kubectl-write kubectl kubectl
            # An absolute path, so the wrapper works where ~/.local/bin is not on PATH
            # (sh -c, watch, launchd). kubectl-ro itself still finds kubectl through PATH.
            set -l guard (command -s kubectl-ro)
            if test -n "$guard"
                __kube_ctx_sync_install $alias $alias-kubectl $guard kubectl
            else
                # Never leave a writable kubectl under the read-only name.
                rm -f $bin_dir/$alias-kubectl $comp_dir/$alias-kubectl.fish
                echo "  skip $alias-kubectl (kubectl-ro not on PATH; run install.sh)" >&2
                set failed 1
            end
        end
    end

    # Make the wrappers callable in this shell right away (new shells get it from conf.d).
    fish_add_path -g -p $bin_dir

    set -l cur (kubectl config current-context 2>/dev/null)
    if test -n "$cur"
        echo
        echo "hint: ~/.kube/config still has current-context='$cur', so bare kubectl/k9s/flux use it."
        echo "      to force explicit contexts everywhere:  kubectl config unset current-context"
    end
    return $failed
end

function __kube_ctx_sync_context_of --argument-names cfg
    kubectl config view --kubeconfig $cfg -o jsonpath='{.contexts[0].name}'
end

function __kube_ctx_sync_install --argument-names alias name target cmd
    # name: the wrapper, target: what it execs, cmd: whose fish completion it gets
    set -l bin $KUBE_CTX_DIR/bin/$name
    set -l comp $KUBE_CTX_DIR/completions/$name.fish
    __kube_ctx_sync_wrapper $alias $target >$bin
    chmod 755 $bin
    __kube_ctx_sync_completion $name $cmd >$comp
    or begin
        echo "  skip completion for $name (no cobra-style 'completion fish' in $cmd)" >&2
        rm -f $comp
    end
end

function __kube_ctx_sync_wrapper --argument-names alias cmd
    # A plain sh executable rather than a fish function so it also works from
    # `watch`, `xargs`, tmux, bash (Claude's Bash tool), ... anything using `sh -c`.
    # Paths go in sh single quotes, with any ' in them written as '\''.
    printf '%s\n' \
        '#!/bin/sh' \
        '# generated by kube-ctx-sync; edit the kubeconfig / .env next to it, not this file' \
        "d='"(string replace -a -- "'" "'\\''" $KUBE_CTX_DIR)"'" \
        "export KUBECONFIG=\"\$d/$alias.yaml\"" \
        "if [ -f \"\$d/$alias.env\" ]; then set -a; . \"\$d/$alias.env\"; set +a; fi" \
        "exec '"(string replace -a -- "'" "'\\''" $cmd)"' \"\$@\""
end

function __kube_ctx_sync_completion --argument-names name cmd
    # cobra's fish completion is parameterised only by the program name, so
    # re-targeting it at the wrapper is a rename: `complete -c <alias>-<cmd>` and
    # `$args[1] __complete ...` then go through the wrapper (and its KUBECONFIG).
    # Internal helper names get an underscore prefix because fish forbids '-' in
    # variable names.
    set -l internal "__"(string replace -a -- - _ $name)"_"
    $cmd completion fish 2>/dev/null | sed \
        -e "s/__$cmd"'_/__KUBE_CTX_PFX_/g' \
        -e "s/$cmd/$name/g" \
        -e "s/__KUBE_CTX_PFX_/$internal/g"
    # pipestatus: fail only if the tool itself has no fish completion
    test $pipestatus[1] -eq 0
end
