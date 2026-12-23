<template>
  <div ref="el" class="earth-rally-creator" tabindex="-1"></div>
</template>

<script setup>
import { ref, onMounted, onUnmounted } from "vue"
import { mount } from "./creator.js"
import { gameBridge } from "./bridge.js"

const el = ref(null)
let page = null
onMounted(() => { page = mount(el.value, gameBridge()) })
onUnmounted(() => { page && page.destroy() })
</script>

<style scoped>
.earth-rally-creator { position: absolute; inset: 0; outline: none; pointer-events: auto; }
</style>
