Page({
  data: { inChatTool: false },

  onShow() {
    const inChatTool = typeof wx.getApiCategory === "function" && wx.getApiCategory() === "chatTool";
    this.setData({ inChatTool });
  },
});
