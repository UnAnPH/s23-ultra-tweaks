.class public final Lcom/android/systemui/power/feature/charginginfo/ChargingNotification$show$1;
.super Ljava/lang/Object;

# Test fixture for noticehook.py (tools/chargewatts/test_hooks.py), not SystemUI's class: a stand-in with the
# shape the hook relies on. run() takes the text from getContentText(model) and hands it to buildNotification.

.method public final run()V
    .locals 4

    iget-object v0, p0, Lcom/android/systemui/power/feature/charginginfo/ChargingNotification$show$1;->formatter:Lcom/android/systemui/power/feature/charginginfo/ChargingNotificationTextFormatter;

    iget-object v2, p0, Lcom/android/systemui/power/feature/charginginfo/ChargingNotification$show$1;->$model:Lcom/android/systemui/power/feature/charginginfo/ChargingInfoRenderModel;

    invoke-virtual {v0, v2}, Lcom/android/systemui/power/feature/charginginfo/ChargingNotificationTextFormatter;->getContentText(Lcom/android/systemui/power/feature/charginginfo/ChargingInfoRenderModel;)Ljava/lang/String;

    move-result-object v1

    invoke-static {v1}, Lcom/android/systemui/statusbar/S23Wifi7;->cwText(Ljava/lang/String;)Ljava/lang/String;

    move-result-object v1

    iget-object v3, p0, Lcom/android/systemui/power/feature/charginginfo/ChargingNotification$show$1;->this$0:Lcom/android/systemui/power/feature/charginginfo/ChargingNotification;

    const-string v0, "title"

    invoke-static {v3, v2, v0, v1}, Lcom/android/systemui/power/feature/charginginfo/ChargingNotification;->access$buildNotification(Lcom/android/systemui/power/feature/charginginfo/ChargingNotification;Lcom/android/systemui/power/feature/charginginfo/ChargingInfoRenderModel;Ljava/lang/String;Ljava/lang/String;)Landroid/app/Notification;

    return-void
.end method
