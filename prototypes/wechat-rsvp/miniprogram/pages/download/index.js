Page({
  data: { failed: false },
  onLoadError() {
    console.warn("[wechat-rsvp] unable to load the Plainstride download page in web-view");
    this.setData({ failed: true });
  },
});
