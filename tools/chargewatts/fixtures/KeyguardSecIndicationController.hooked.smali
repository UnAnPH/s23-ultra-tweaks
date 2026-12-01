.class public final Lcom/android/systemui/statusbar/KeyguardSecIndicationController;
.super Ljava/lang/Object;

# Test fixture for hook.py (tools/chargewatts/test_hooks.py), not SystemUI's class: a stand-in with the shape
# the hook relies on. The first addIndicationTimeout call posts another event and must be passed over; the
# second posts BATTERY, followed by addIndication(BATTERY_RESTING, <same text>).

.method public final addInitialIndication()V
    .locals 8

    const-string v0, "owner"

    const/4 v3, 0x0

    const/4 v4, 0x0

    sget-object v2, Lcom/android/systemui/statusbar/IndicationEventType;->OWNER_INFO:Lcom/android/systemui/statusbar/IndicationEventType;

    invoke-virtual {p0, v2, v0, v3, v4}, Lcom/android/systemui/statusbar/KeyguardSecIndicationController;->addIndicationTimeout(Lcom/android/systemui/statusbar/IndicationEventType;Ljava/lang/CharSequence;Landroid/content/res/ColorStateList;Z)V

    const-string v0, "45 m until full"

    sget-object v6, Lcom/android/systemui/statusbar/IndicationEventType;->BATTERY:Lcom/android/systemui/statusbar/IndicationEventType;

    invoke-static {v0}, Lcom/android/systemui/statusbar/S23Wifi7;->cw(Ljava/lang/CharSequence;)Ljava/lang/CharSequence;

    move-result-object v0

    invoke-virtual {p0, v6, v0, v3, v4}, Lcom/android/systemui/statusbar/KeyguardSecIndicationController;->addIndicationTimeout(Lcom/android/systemui/statusbar/IndicationEventType;Ljava/lang/CharSequence;Landroid/content/res/ColorStateList;Z)V

    sget-object v4, Lcom/android/systemui/statusbar/IndicationEventType;->BATTERY_RESTING:Lcom/android/systemui/statusbar/IndicationEventType;

    invoke-virtual {p0, v4, v0}, Lcom/android/systemui/statusbar/KeyguardSecIndicationController;->addIndication(Lcom/android/systemui/statusbar/IndicationEventType;Ljava/lang/CharSequence;)V

    return-void
.end method
