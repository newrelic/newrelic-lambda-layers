'use strict'

const { spawn } = require('node:child_process')

let slsOfflineProcess

exports.startSlsOffline = async function startSlsOffline() {
  return new Promise((resolve) => {
    slsOfflineProcess = spawn("serverless", ["offline", "start"], {cwd: __dirname})

    const onData = (data) => {
      if (data.toString().includes('Server ready:')) {
        resolve(slsOfflineProcess)
      }
    }
    slsOfflineProcess.stdout.on('data', onData)
    slsOfflineProcess.stderr.on('data', onData)
  })
}

exports.stopSlsOffline = function stopSlsOffline() {
  slsOfflineProcess.kill()
}
