# 虎牙官网播放器：选定方法原文

来源：https://a.msstatic.com/huya/h5player/room/2611021517/vplayer.js
SHA-256：`19827926af6cd665ccd13213bab872b226dc98c9bae76ab026dc28f83bb18b7b`

Independent Babel AST extraction, not REA Evidence; offsets are zero-based UTF-16 source positions.

## FlvStreamProxy.startLoad

UTF-16 offset：542481–542646

```javascript
{key:"startLoad",value:function(e){m.a.log("FlvStreamProxy.startLoad type=".concat(this._type," %cstartDts=").concat(e),"color:red"),this._startDts=e,this._state=1}}
```

## FlvStreamProxy.setOutputDts

UTF-16 offset：542809–543106

```javascript
{key:"setOutputDts",value:function(e){var t=e.videoDts,i=e.audioDts;m.a.log("FlvStreamProxy.setOutputDts type=".concat(this._type," %cvideoDts=").concat(t," %caudioDts=").concat(i),"color:green","color:red"),this._outputVideoDts=t,this._outputVideo=!1,this._outputAudioDts=i,this._outputAudio=!1}}
```

## FlvStreamProxy._onFlvTag

UTF-16 offset：543107–543418

```javascript
{key:"_onFlvTag",value:function(e){this._saveTimestamp(e),-1===this._startDts?this.trigger(i.Events.FLV_TAG,e):(0===e.packetType?(m.a.log("FlvStreamProxy._onFlvTag type=".concat(this._type," %cconfigTag dts=").concat(e.timestamp),"color:blue"),this._saveConfigTag(e)):this._checkState(e),this._checkOutput(e))}}
```

## FlvStreamProxy._checkState

UTF-16 offset：544578–546211

```javascript
{key:"_checkState",value:function(e){1===this._state&&e.isVideo()&&e.timestamp>=this._startDts&&(m.a.log("FlvStreamProxy._checkState type=".concat(this._type," state change to CATCH_START_DTS, %cstartDts=").concat(this._startDts," videoDts=").concat(e.timestamp),"color:green"),this._state=2,this.trigger(i.Events.CATCH_START_DTS)),2===this._state&&(e.isVideo()?!this._outputVideo&&e.timestamp>this._outputVideoDts&&(m.a.log("FlvStreamProxy._checkState type=".concat(this._type," outputVideo=true, %ccurVideoDts=").concat(e.timestamp," outputVideoDts=").concat(this._outputVideoDts),"color:green"),this._outputVideo=!0,e.timestamp-this._outputVideoDts>100&&("cdn"!==this._type&&(this._state=4),m.a.warn("FlvStreamProxy._checkState type=".concat(this._type," dis=").concat(e.timestamp-this._outputVideoDts,",  state change to ").concat(this._state,", %ccurVideoDts=").concat(e.timestamp," outputVideoDts=").concat(this._outputVideoDts),"color:green"))):e.isAudio()&&!this._outputAudio&&e.timestamp>this._outputAudioDts&&(m.a.log("FlvStreamProxy._checkState type=".concat(this._type," outputAudio=true, %ccurAudioDts=").concat(e.timestamp," outputAudioDts=").concat(this._outputAudioDts),"color:red"),this._outputAudio=!0),4===this._state?this.trigger(i.Events.DIS_ERROR):this._outputVideo&&this._outputAudio&&(m.a.log("FlvStreamProxy._checkState type=".concat(this._type," state change to CATCH_OUTPUT_DTS, %ccurVideoDts=").concat(this.lastVideoDts," outputVideoDts=").concat(this._outputVideoDts," %ccurAudioDts=").concat(this.lastAudioDts," outputAudioDts=").concat(this._outputAudioDts),"color:green","color:red"),this._state=3))}}
```

## FlvStreamProxy._checkOutput

UTF-16 offset：546212–546552

```javascript
{key:"_checkOutput",value:function(e){4!==this._state&&(3===this._state?(this._outputVideoConfig(),this._outputAudioConfig(),this._outputTag(e)):e.isVideo()&&this._outputVideo?(this._outputVideoConfig(),this._outputTag(e)):e.isAudio()&&this._outputAudio?(this._outputAudioConfig(),this._outputTag(e)):this.trigger(i.Events.INVALID_TAG,e))}}
```

## FlvLoader.reset

UTF-16 offset：547549–547841

```javascript
{key:"reset",value:function(){this.lastGetProxyTime=0,this.status=0,this.url=null,this.started&&(m.a.log("FlvLoader.reset"),this.link.url&&this.hisLinks.addHis(this.link),this.flvStream.reset(),this.flvStream.off(Dt.Events.FLV_TAG,this._onFlvTag,this),this.link.destroy(!1),this._newLink())}}
```

## FlvLoader.onclose

UTF-16 offset：548864–549057

```javascript
{key:"onclose",value:function(){E.a.hasOwnProperty("_toPcdn")||(m.a.log("FlvLoader.onclose"),this.started&&(this.flvPlayer.onClosed(),this.lastGetProxyTime=0,this.needRetry&&this.getProxy()))}}
```

## FlvLoader.onCheckConnect

UTF-16 offset：549910–550159

```javascript
{key:"onCheckConnect",value:function(e){this.connected||(this.needRetry?this.getProxy():e-this.lastGetProxyTime>15e3&&0!=this.lastGetProxyTime&&this.flvPlayer&&this.flvPlayer.onLoadTimeout&&(this.flvPlayer.onLoadTimeout(),this.lastGetProxyTime=0))}}
```

## FlvLoader.getProxy

UTF-16 offset：550160–550491

```javascript
{key:"getProxy",value:function(){var e=P.a.now();e-this.lastGetProxyTime<this.getProxyPeriod||(m.a.log("FlvLoader.getProxy lastGetProxyTime="+this.lastGetProxyTime+" now="+e+" period="+this.getProxyPeriod),this.reset(),this.lastGetProxyTime=e,this.getProxyPeriod=Math.min(2*this.getProxyPeriod,128e3),this.flvPlayer.requestUrl())}}
```

## LoaderCtrlConnect._connect

UTF-16 offset：579960–580473

```javascript
{key:"_connect",value:function(e,t){this._cdnCnt++,e=this._getUrlParams(e,!1,t),m.a.log("LoaderCtrl._connect",e),this._flvPlayer.anticode.off(Mi.Events.REFRESH,this._onAnticodeRefresh,this),this._stopPcdn(t);var i=e,s=this._flvPlayer.mse.getIframePts();s>0&&(-1!==i.indexOf("?")?i+="&startPts=".concat(s):i+="?startPts=".concat(s)),this._flvLoader.connect(i,s>0?s:-1),this._loader=this._flvLoader,this.url=this._flvLoader.url?this._flvLoader.url:e,this._flvPlayer.stat.setComDim(v.a.DIM_COM.STREAM_URL,this.url)}}
```

## LoaderCtrl._onPcdn302EventHandler

UTF-16 offset：588087–590443

```javascript
{key:"_onPcdn302EventHandler",value:function(e){if(!this._flvPlayer||!this._flvPlayer.info||this._flvPlayer.info.use302Pcdn)switch(e.type){case es.BaseEvents.GATHER_SUC:this._gatherSuc=!0,m.a.log("LoaderCtrl._onPcdn302EventHandler, GATHER_SUC",this._loader!==this._pcdn302Loader),this._checkSwapToPcdn(P.a.now())||this._loader===this._pcdn302Loader||(this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.GATHER_SUC),this.setFlvPcdnState(Qi.GATHER_SUC));break;case es.BaseEvents.GATHER_FAIL:m.a.log("LoaderCtrl._onPcdn302EventHandler, GATHER_FAIL",e.data),this._gatherSuc=!1,this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.GATHER_FAIL),this.setFlvPcdnState(Qi.GATHER_FAIL);break;case es.LoadEvents.LOAD_SUC:m.a.log("LoaderCtrl._onPcdn302EventHandler, LOAD_SUC"),this._failCnt=0,this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.LOAD_SUC),this.setFlvPcdnState(Qi.LOAD_SUC),this._beforeSwap(2);break;case es.LoadEvents.DATA:this._flvPlayer.onData(e.data,2);break;case es.LoadEvents.SWAP_SUC:this._pcdn302Loader.flvStream.setOutputDts(this._flvLoader.flvStream.getOutputDts()),this._flvLoader.close();break;case es.LoadEvents.DIS_ERROR:this._disError302();break;case es.LoadEvents.FLV_TAG:this._flvPlayer.onFlvTag(e.tag);break;case es.LoadEvents.INVALID_TAG:this._flvPlayer.onInvalidTag(e.tag,2);break;case es.LoadEvents.CONNECT_TIMEOUT:m.a.log("LoaderCtrl._onPcdn302EventHandler, CONNECT_TIMEOUT"),this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.CONNECT_TIMEOUT),this.setFlvPcdnState(Qi.CONNECT_TIMEOUT),this._swapToCdn(e.type);break;case es.LoadEvents.DATA_TIMEOUT:var t=this._flvPlayer.getBufferLen();m.a.log("LoaderCtrl._onPcdn302EventHandler, DATA_TIMEOUT, bufLen=".concat(t)),this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.LOAD_DATA_TIMEOUT),this._pcdn302Loader.onDataTimeout(),this.setFlvPcdnState(Qi.LOAD_DATA_TIMEOUT),this._swapToCdn(e.type);break;case Yi.LoadEvents.LOAD_FAIL:m.a.log("LoaderCtrl._onPcdn302EventHandler, LOAD_FAIL"),this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.LOAD_FAIL),this.setFlvPcdnState(Qi.LOAD_FAIL),this._swapToCdn(e.type);break;case es.LoadEvents.KICK_ERROR:m.a.log("LoaderCtrl._onPcdn302EventHandler, KICK_ERROR"),this._flvPlayer.stat.setComDim(v.a.DIM_COM.FLV_PCDN_STATE,Qi.KICK_ERROR),this.setFlvPcdnState(Qi.KICK_ERROR),this._swapToCdn(e.type)}}}
```

## LoaderCtrl._swapToPcdn

UTF-16 offset：590977–592068

```javascript
{key:"_swapToPcdn",value:function(){this._pullNum=1,this._flvPlayer.anticode.on(Mi.Events.REFRESH,this._onAnticodeRefresh,this),this._flvPlayer&&this._flvPlayer.info&&1===this._flvPlayer.info.usePcdn&&this._doPcdnEventHandler(Yi.LoadEvents,!0);var e=this._flvPlayer.getBufferLen(),t=this._flvPlayer.mse,i=t.parser||{},s=0,a=0,r=0;0===f.a.pcdnFlvSyncMob?(s=t.curVideoDts,a=t.curAudioDts,r=i.lastParseDts):(s=this._flvLoader.flvStream.lastVideoDts,a=this._flvLoader.flvStream.lastAudioDts,r=s),m.a.log("LoaderCtrl.swapToPcdn vDts=".concat(s," aDts=").concat(a," startDts=").concat(r,", bufLen=").concat(e)),this._flvPlayer&&this._flvPlayer.info&&this._flvPlayer.info.use302Pcdn?(s===r?this._startDtsType=0:a===r&&(this._startDtsType=1),this._pcdn302Loader.usePcdn=!0,this.startDts=r,this._pcdn302Loader.startLoad({startDts:r}),this._loader=this._pcdn302Loader,this._flvPlayer.stat.setComDim(v.a.DIM_COM.IS_MOSAIC,1)):(this._pcdnLoader.startLoad(this._getUrl(!0),{startDts:r}),this._loader=this._pcdnLoader),this._flvPlayer.stat.addCore(v.a.CORE.GET_STREAM_CNT,1),this._flvPlayer.swapToPcdn()}}
```

## LoaderCtrl._swapToCdn

UTF-16 offset：592069–593049

```javascript
{key:"_swapToCdn",value:function(e){this._pullNum=1;var t=this._loader!==this._flvLoader,i=this._flvPlayer.getBufferLen();if(m.a.log("LoaderCtrl.swapToCdn reason=".concat(e," swap=").concat(t,", bufLen=").concat(i)),t){if(this._flvPlayer.tsdb.sendMetrics([this._flvPlayer.stat.createAct(v.a.ACT.PCDN_TO_CDN,{str:[e]})]),this._failCnt++,this._flvPlayer&&this._flvPlayer.info&&this._flvPlayer.info.use302Pcdn){if(1==E.a._testPaid)return;this._swapTs=P.a.now()+1e4*Math.min(f.a.pcdn302FlvCfg[0]||6,this._failCnt)}else this._swapTs=P.a.now()+1e4*Math.min(6,this._failCnt);this._flvPlayer.stat.addCore(v.a.CORE.SWITCH_CDN_CNT,1),this._beforeSwap(1),this._flvPlayer.initInfo(this._flvPlayer.info,!1),this._connect(this._flvPlayer.info.url,e),1===f.a.pcdnFlvSyncMob&&this._flvLoader.flvStream.setOutputDts(this.getCdnOutputDts()),this._flvPlayer&&this._flvPlayer.info&&1==this._flvPlayer.info.use302Pcdn&&(this._gatherSuc=!1),this._pcdn302Loader.usePcdn=!1,this._flvPlayer.swapToCdn()}}}
```

## LoaderCtrl.getCdnOutputDts

UTF-16 offset：593050–593275

```javascript
{key:"getCdnOutputDts",value:function(){var e=this._pcdn302Loader.flvStream.getOutputDts(),t=this._flvLoader.flvStream.getOutputDts();return{videoDts:Math.max(e.videoDts,t.videoDts),audioDts:Math.max(e.audioDts,t.audioDts)}}}
```

## FlvPlayer.startUrl

UTF-16 offset：637175–639156

```javascript
{key:"startUrl",value:function(e){if(this.isUsePcnd302=!1,this.initDomain(e),this.started){this.initInfo(e);var t=P.a.now();if(this.businessStartCost=0,this.UIStartCost=0,this.loadStartTs=0,this.startTimeStamp=Number(e.startTimeStamp)||0,e.noNeedSendVideoLoadTime?this.noNeedSendVideoLoadTime=!0:(this.businessStartCost=Math.floor(e.startTimeStamp>1?(new Date).getTime()-e.startTimeStamp:0),this.noNeedSendVideoLoadTime=!1),e.uistartTs&&e.uistartTs>0&&(this.UIStartCost=Math.floor((new Date).getTime()-e.uistartTs)),this.startTs=t,m.a.log("FlvPlayer(".concat(this._id,").startNow"),Date.now(),t),this.startTime=t,this.backToP2P.initJumpTs(t),this.loadFlvStatus=0,this.mse.setPushGop(f.a.pushGop),re.isNeedAud()?this.mse.setDeleteH264Aud(-1===f.a.deleteH264Aud.indexOf(e.presenterUid)?0:1):this.mse.setDeleteH264Aud(0),e.latencyLevel){var i=f.a.latency[e.latencyLevel];i||(i=[3e3,2e3,4e3,2e3]),this.mse.latencySeek=i[3],this.mse.setJitter(i[0],i[1],i[2])}else this.enableLowLatency?f.a.setLowLatency(this.mse):f.a.setJitterCfg(this.mse,e.presenterUid,e.curBitrate,"flv");var s=this.h265Proxy.isReady||this.h265Proxy.isH265MseCodec;this.isH265=s;var a=this.isUseAV1(e);this.isAv1=a,this.stat.setComDim(v.a.DIM_COM.ORIGINAL_BITRATE,0===e.originalBitrate?1:0),this.stat.setComDim(v.a.DIM_COM.H265,a?9:s?1:0),this.stat.setComDim(v.a.DIM_COM.V_DECODEC,a?2:s?1:0),this.stat.setComDim(v.a.DIM_COM.P2P,v.a.LIVE_TYPE.FLV),this.stat.setComDim(v.a.DIM_COM.STREAM_TYPE,1),this.eventEmitter&&this.eventEmitter.roomRecordStat&&this.eventEmitter.roomRecordStat.startStream(e.presenterUid,e.lineType,e.curBitrate,s?"h265":"h264","flv"),s&&this._hyPlayer.tsdbUtil.sendMetrics([this.stat.createAct(v.a.ACT.H265_STATUS,{value:[0],str:[0]})]),this.statSwitch.check(e,!1),delete e.pullStreamFrom,this.startFastSample(),this._startContinueBuffer(),this.httpErrorCode=0,this.loader.connect(e.url,null==this.videoElement),Te.setCdnDomain(this.stat,this.info.url,this.info.sStreamName),this.startPlayer()}}}
```

## FlvPlayer._switchStart

UTF-16 offset：639553–639887

```javascript
{key:"_switchStart",value:function(e,t){this.initInfo(this.info),-1!==this.info.url.indexOf("?")?this.info.url+="&startPts=".concat(t):this.info.url+="?startPts=".concat(t),this.mse.parser.reset(),this.loader.close(),1==E.a._testBack?E.a._testBack=0:(this.startTs=P.a.now(),this.loader.connect(this.info.url)),this.updateFlvConfig()}}
```

## FlvPlayer.requestUrl

UTF-16 offset：643131–643866

```javascript
{key:"requestUrl",value:function(){var e=this.info,t=e.domainList;if(t&&e._domain){var i=new RegExp("//(.*?)"+e._domain+"/"),s=t.shift();return s?(this.cdnip=s,this.stat.setExtDim(v.a.DIM_EXT.CDN_IP,s),m.a.warn("FlvPlayer(".concat(this._id,").requestUrl change domain to ").concat(s)),e.sFlvUrl=e.sFlvUrl.replace(i,"//"+s+"/"+e._domain+"/")):(this.cdnip="",this.stat.delDim(v.a.DIM_EXT.CDN_IP),m.a.warn("FlvPlayer(".concat(this._id,").requestUrl change domain to ").concat(e._domain)),e.sFlvUrl=e.sFlvUrl.replace(i,"//"+e._domain+"/"),delete e.domainList),this._reportFlvFlow(),void this.startUrl(e)}this._hyPlayer.isPaidRoom&&this._hyPlayer.payCount403>=f.a.payRoomCfg[1]||(m.a.log("FlvPlayer.requestUrl"),this.triggerUnAvailible())}}
```

## MSEPlayer.onJitterTimer

UTF-16 offset：1001885–1004164

```javascript
{key:"onJitterTimer",value:function(e,t){if(this.playing&&("ts"!=this.videoType||this.isLive)&&this.autoJitter&&!this.autoBitrateJitter){var i=this.getPlayVideo();if(i){var s=this.getBufferLen();if(f.a.getEnableJumpBuffer()||this.isShieldAudio){var a=P.a.now();if(this.latencySeek>0&&s>4e3)return void(i.currentTime+=s-this.latencySeek);if(this.enableLowLatency&&s>Number(f.a.jitLowLatency))i.currentTime+=s-f.a.jitLowLatency;else{var r=this.getFrameBufferLen();1==f.a.jumpBufferCfg2[0]&&(s+=r);var n=s-this.JITTER_BUFLEN;if(a-this.startPlayTime<this.startCd)return;if(this.isShieldAudio){var o=r+s,h=this.JITTER_BUFLEN+f.a.shieldAudioCfg[1],u=this.JITTER_BUFLEN;if(this.printJitter&&m.a.log("[mse-".concat(this._num_,"] MSEPlayer.onJitterTimer.shield bufLen=").concat(s,",frameBufLen=").concat(r,",minusBuffer=").concat(n,",newBuf=").concat(o-n)),(n=o-h)<=0)return;if(s-n<u&&(n=s-u),n<0)return}if(this.isStartBuffer)n>=f.a.jumpBufferCfg[1]&&(this.isRevFastOver||a-this.startPlayTime>=this.startCdMax)&&this.setJumpBufferCurrentTime(n,s,1,a);else if(a-this.setVideoCurrentTime>=this.bufferCd||0==this.setVideoCurrentTime){if(a-this.startMoreBufferTime>=this.bufferMoreContinueTime&&0!=this.startMoreBufferTime)return void this.setJumpBufferCurrentTime(n,s,2,a);n>=f.a.jumpBufferCfg[1]?0==this.startMoreBufferTime&&(this.startMoreBufferTime=a):this.startMoreBufferTime=0}}}else if(this.latencySeek>0&&s>4e3)i.currentTime+=s-this.latencySeek;else try{var l=0;if(s<this.JITTER_BUFMIN?l=s-this.JITTER_BUFLEN:s>this.JITTER_BUFMAX&&(l=s-this.JITTER_BUFMAX),this.enableLowLatency&&s>Number(f.a.jitLowLatency))i.playbackRate=1.1;else if(this.playbackrateChangeAccess){l=Number(E.a.ab_adjust)||l,1!=i.playbackRate&&this.isPlaybackRateNormal&&m.a.log("[mse-".concat(this._num_,"] MSEPlayer.onJitterTimer.playbackRate="),i.playbackRate),1!=i.playbackRate?this.isPlaybackRateNormal=!1:this.isPlaybackRateNormal=!0,this.playbackRateSet(l)}else i.playbackRate=1;-1===Number(E.a._print_ab_log)&&m.a.log("[mse-".concat(this._num_,"] BUFMIN: %d, BUFMAX: %d, BUFLEN:%d, bufLen: %d, adjust: %d, playbackRate: %f"),this.JITTER_BUFMIN,this.JITTER_BUFMAX,this.JITTER_BUFLEN,s,l,i.playbackRate)}catch(e){m.a.error("[mse-".concat(this._num_,"] MSEPlayer.onJitterTimer set playbackRateSet error"),e)}}}}}
```

## AutoBitrate._switchUp

UTF-16 offset：1030557–1031367

```javascript
{key:"_switchUp",value:function(e){if(e||(e=this._curBitrate),this._curBitrate<this.maxBitrate){if(0===this._switchState){for(var t=null,i=this._bitrateList.length-1;i>=0;i--){var s=this._bitrateList[i];if(s.bitrate>e&&!this._badRate.hasBitrate(s.bitrate)&&s.bitrate<=this.maxBitrate&&!this._isBadBitrate(s.bitrate)){t=s;break}}if(t){if(this._player&&this._player.getIsEnableAuto&&!this._player.getIsEnableAuto(t))return void(this._switchUpReason=Fs);m.a.log("CtrlBitrate._switchUp suc"),this._setPlaybackrate(!0),this._seg.start({type:gs,playerType:this._player._type}),this._switchState=1,this._beforeSwitchCb&&this._beforeSwitchCb(t),this._autoMonitor.start(gs,this.switchType)}else this._bitrateList[0].bitrate>this.maxBitrate?this._switchUpReason=Ls:this._switchUpReason=bs}}else this._switchUpReason=Os}}
```

## AutoBitrate.addBadQuality

UTF-16 offset：1031368–1031712

```javascript
{key:"addBadQuality",value:function(e,t,i){e=e||P.a.now(),m.a.log("CtrlBitrate.addBadQuality started=".concat(this._started," switchState=").concat(this._switchState)),this._started&&0===this._switchState&&this._badRate.addBadQuality(this._curBitrate,e,t,i)&&(this._badRate.reset(),m.a.log("CtrlBitrate pause down!"),this._switchDownBefore())}}
```

## AutoBitrate._switchDown

UTF-16 offset：1032055–1033266

```javascript
{key:"_switchDown",value:function(e){var t=P.a.now();f.a.autoCfg&&0!=this.switchStartTime&&t-this.switchStartTime<f.a.autoCfg.noRederTime&&this._upGap.addFail(this._lastBitrate,this._curBitrate===this._minBitrate),e||(e=this._curBitrate),this.switchStartTime=0;for(var i=this.badQualityCoderatebps,s=this._bitrateList.length,a=null,r=0;r<s;r++){var n=this._bitrateList[r];if(n.bitrate<e&&!this._isBadBitrate(n.bitrate)){if(n.bitrate===this._minBitrate||n.bitrate<=this._switchDownBitrate)a=n;else{var o=this._getDownInfo(r+1,s);a=!o||o.bitrate<this._switchDownBitrate?n:o}break}}if(a){if(this._player&&this._player.getIsEnableAuto&&!this._player.getIsEnableAuto(a))return void(this._switchDownReason=xs);m.a.log("CtrlBitrate._switchDown suc"),this._setPlaybackrate(!0),this._seg.start({type:Ss,playerType:this._player._type}),this._switchState=3,this._beforeSwitchCb&&this._beforeSwitchCb(a),this._autoMonitor.start(Ss,this.switchType)}else{m.a.log("CtrlBitrate._switchDown fail bad_host=".concat(this._badRate.getBitrates()," bad_svr=").concat(i.join(",")));var h=this._bitrateList[s-1];-1!==i.indexOf(1e3*h.bitrate)?this._switchDownReason=Us:this._badRate.hasBitrate(h.bitrate)&&(this._switchDownReason=Hs)}}}
```
