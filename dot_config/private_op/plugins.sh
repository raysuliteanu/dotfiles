export OP_PLUGIN_ALIASES_SOURCED=1
alias aws="op plugin run -- aws"
huggingface-cli() {
    op plugin run -- huggingface-cli "$@"
}
hf() {
    op plugin run -- hf "$@"
}
gh() {
    op plugin run -- gh "$@"
}
