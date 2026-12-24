// Finicky's rules (SPEC §6, Links from other apps): issues and PRs of the repositories PR Desk
// shows (`ItemLink.repos`, to be kept the same here) open in it, T3 Code's sessions in T3 Code, everything else in Yab.
// Set up once: brew install --cask finicky && ln -s "$PWD/scripts/finicky.js" ~/.finicky.js
// By path: development builds of PR Desk have the same bundle id.
const PR_DESK = "/Applications/PR Desk.app";
const YAB = "/Applications/yab.app";
const T3_CODE = "com.t3tools.t3code";

export default {
  defaultBrowser: YAB,
  rewrite: [
    {
      // T3 Code's sessions, as `AgentSession` rewrites them too: it takes a web link for a page to
      // show, and only its own scheme for a session to open.
      match: (url) => url.hostname === "app.t3.codes" && url.pathname.startsWith("/threads/"),
      url: (url) => url.href.replace(/^https?:\/\/app\.t3\.codes\//, "t3code://"),
    },
  ],
  handlers: [
    {
      // Not what PR Desk itself opens: "Open on GitHub" is for the browser.
      match: (url, { opener }) =>
        !opener?.bundleId?.startsWith("com.bugenzhao.PRDesk") &&
        /^(www\.)?github\.com$/i.test(url.hostname) &&
        /^\/(vllm-project|BugenZhao)\/vllm\/(pull|issues)\/\d+(\/|$)/i.test(url.pathname),
      browser: PR_DESK,
    },
    { match: (url) => url.protocol === "t3code:", browser: T3_CODE },
  ],
};
