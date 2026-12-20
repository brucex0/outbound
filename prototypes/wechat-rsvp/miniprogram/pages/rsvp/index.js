const { createSession, UNITS } = require("../../rsvp.js");
const { canReturnToApp } = require("../../appLink.js");

const PROBE_PAGE = "/chat-tools/pages/index";

Page({
  data: {
    returnToApp: false,
    units: UNITS,
    showProbe: false,
    probePending: false,
    probeStatus: "",
  },

  onLoad(options) {
    this.session = createSession();
    this.setData({ showProbe: options.probe === "1" });
    this.render();
  },

  onShow() {
    this.setData({ returnToApp: canReturnToApp(wx.getEnterOptionsSync()) });
  },

  onAppError() {
    console.warn("[wechat-rsvp] return to mobile app unavailable");
    this.setData({ returnToApp: false });
    wx.showToast({ title: "无法直接打开，请使用下载链接", icon: "none" });
  },

  render(complete) {
    this.setData(this.session.snapshot(), complete);
  },

  onOpen() {
    this.session.open();
    this.render();
  },

  onCancel() {
    this.session.cancel();
    this.render();
  },

  onInput({ currentTarget, detail }) {
    const { id, field } = currentTarget.dataset;
    this.session.setField(id, field, detail.value);
  },

  onUnitChange({ currentTarget, detail }) {
    this.session.setField(currentTarget.dataset.id, "unit", UNITS[Number(detail.value)]);
    this.render();
  },

  onAddCompanion() {
    this.session.addCompanion();
    this.render();
  },

  onRemoveCompanion({ currentTarget }) {
    this.session.removeCompanion(currentTarget.dataset.id);
    this.render();
  },

  onSend() {
    const sent = this.session.send();
    this.render(() => {
      if (sent) {
        wx.showToast({ title: this.data.announcement, icon: "none" });
      } else if (this.data.error) {
        const { id, field } = this.data.error;
        wx.pageScrollTo({ selector: "#" + id + "-" + field, offsetTop: -72, duration: 0 });
      }
    });
  },

  onWithdraw() {
    if (this.session.withdraw()) {
      this.render();
      wx.showToast({ title: this.data.announcement, icon: "none" });
    }
  },

  onArrival() {
    if (this.session.toggleArrival()) {
      this.render();
      wx.showToast({ title: this.data.arrived ? "已到场" : "已撤销到场", icon: "none" });
    }
  },

  onProbe() {
    if (!this.data.showProbe || this.probePending) return;

    if (typeof wx.openChatTool !== "function" || !wx.canIUse("openChatTool")) {
      this.setData({ probeStatus: "当前微信版本不支持聊天工具入口。" });
      return;
    }

    this.probePending = true;
    this.setData({ probePending: true, probeStatus: "" });
    wx.openChatTool({
      url: PROBE_PAGE,
      fail: (error) => {
        const cancelled = /cancel/i.test(error.errMsg || "");
        if (!cancelled) {
          const code = Number.isInteger(error.errCode) ? error.errCode : "unknown";
          console.warn("[wechat-rsvp] openChatTool failed", code);
        }
        this.setData({
          probeStatus: cancelled ? "已取消打开聊天工具。" : "聊天工具暂不可用，可继续在本地试用报名。",
        });
      },
      complete: () => {
        this.probePending = false;
        this.setData({ probePending: false });
      },
    });
  },
});
