// Finicky's rules (SPEC §6, Links from other apps): issues and PRs of the repositories PR Desk
// shows (`ItemLink.repos`, to be kept the same here) open in it, everything else in Yab.
// Set up once: brew install --cask finicky && ln -s "$PWD/scripts/finicky.js" ~/.finicky.js
// By path: development builds of PR Desk have the same bundle id.
const PR_DESK = "/Applications/PR Desk.app";
const YAB = "/Applications/yab.app";

export default {
  defaultBrowser: YAB,
  handlers: [
    {
      // Not what PR Desk itself opens: "Open on GitHub" is for the browser.
      match: (url, { opener }) =>
        !opener?.bundleId?.startsWith("com.bugenzhao.PRDesk") &&
        /^(www\.)?github\.com$/i.test(url.hostname) &&
        /^\/(vllm-project|BugenZhao)\/vllm\/(pull|issues)\/\d+(\/|$)/i.test(url.pathname),
      browser: PR_DESK,
    },
  ],
};
