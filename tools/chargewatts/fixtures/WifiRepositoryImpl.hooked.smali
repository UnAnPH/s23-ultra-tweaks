.class public final Lcom/android/systemui/statusbar/pipeline/wifi/data/repository/prod/WifiRepositoryImpl;
.super Ljava/lang/Object;

# Test fixture for wifihook.py (tools/chargewatts/test_hooks.py), not SystemUI's class: a stand-in with the
# shape the hook relies on. A first branch reuses p1 and returns; then the 6E guard sits right above the
# SIXGE assignment, which falls into the join the other type branches jump to.

.method public final toWifiNetworkModel(Lcom/android/wifitrackerlib/WifiEntry;)Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel;
    .locals 12

    instance-of v0, p1, Lcom/android/wifitrackerlib/MergedCarrierEntry;

    if-eqz v0, :cond_2

    invoke-virtual {p1}, Lcom/android/wifitrackerlib/WifiEntry;->getLevel()I

    move-result p1

    new-instance v0, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$CarrierMerged;

    invoke-direct {v0, p1}, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$CarrierMerged;-><init>(I)V

    return-object v0

    :cond_2
    invoke-virtual {p1}, Lcom/android/wifitrackerlib/WifiEntry;->shouldShowXLevelIcon()Z

    move-result v3

    invoke-virtual {p1}, Lcom/android/wifitrackerlib/WifiEntry;->getLevel()I

    move-result v4

    invoke-virtual {p1}, Lcom/android/wifitrackerlib/WifiEntry;->getTitle()Ljava/lang/String;

    move-result-object v5

    sget-object v6, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$HotspotDeviceType;->NONE:Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$HotspotDeviceType;

    iget-object v2, p1, Lcom/android/wifitrackerlib/WifiEntry;->mWifiInfo:Landroid/net/wifi/WifiInfo;

    if-eqz v2, :cond_b

    invoke-virtual {v2}, Landroid/net/wifi/WifiInfo;->getFrequency()I

    move-result v7

    invoke-virtual {v2}, Landroid/net/wifi/WifiInfo;->getWifiStandard()I

    move-result v2

    invoke-virtual {p1, v7, v2}, Lcom/android/wifitrackerlib/WifiEntry;->checkWifi6EStandard(II)Z

    move-result v2

    goto :goto_4

    :cond_b
    iget-object v2, p1, Lcom/android/wifitrackerlib/WifiEntry;->mSemFlags:Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;

    iget-boolean v2, v2, Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;->has6EStandard:Z

    :goto_4
    iget-object v11, p1, Lcom/android/wifitrackerlib/WifiEntry;->mWifiInfo:Landroid/net/wifi/WifiInfo;
    if-eqz v11, :s23_w7flags
    invoke-virtual {v11}, Landroid/net/wifi/WifiInfo;->getWifiStandard()I
    move-result v11
    goto :s23_w7have
    :s23_w7flags
    iget-object v11, p1, Lcom/android/wifitrackerlib/WifiEntry;->mSemFlags:Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;
    iget v11, v11, Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;->wifiStandard:I
    :s23_w7have
    invoke-static {v11}, Lcom/android/systemui/statusbar/S23Wifi7;->isSeven(I)Z
    move-result v11
    if-eqz v11, :s23_w7no
    sget-object p1, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;->SEVENG:Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;
    goto :goto_5
    :s23_w7no

    if-eqz v2, :cond_c

    sget-object p1, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;->SIXGE:Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;

    :goto_5
    move-object v7, p1

    goto :goto_8

    :cond_c
    iget-object v2, p1, Lcom/android/wifitrackerlib/WifiEntry;->mSemFlags:Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;

    iget v2, v2, Lcom/samsung/android/wifitrackerlib/SemWifiEntryFlags;->wifiStandard:I

    const/4 v7, 0x6

    if-lt v2, v7, :cond_10

    sget-object p1, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;->SIXG:Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;

    goto :goto_5

    :cond_10
    sget-object p1, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;->NONE:Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;

    goto :goto_5

    :goto_8
    new-instance v2, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$Active;

    const/16 v9, 0x20

    const/4 v10, 0x0

    const/4 v8, 0x0

    invoke-direct/range {v2 .. v10}, Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$Active;-><init>(ZILjava/lang/String;Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$HotspotDeviceType;Lcom/android/systemui/statusbar/pipeline/wifi/shared/model/WifiNetworkModel$WifiNetworkType;IILkotlin/jvm/internal/DefaultConstructorMarker;)V

    return-object v2
.end method
