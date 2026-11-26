import { Alert, Box, Button, Stack, Typography } from '@mui/material'
import { useLockFn } from 'ahooks'
import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useSearchParams } from 'react-router'

import claudeIcon from '@/assets/image/claude-app.png'
import { EnhancedCard } from '@/components/home/enhanced-card'
import { launchClaude } from '@/services/cmds'
import { mutate } from '@/services/mutate'
import { openExternalUrl } from '@/utils/open-external-url'

const failureMessages = {
  tunInactive: 'home.claude.tunInactive',
  missingIp: 'home.claude.missingIp',
  ipMismatch: 'home.claude.ipMismatch',
  unsupportedRegion: 'home.claude.unsupportedRegion',
  dnsFailed: 'home.claude.dnsFailed',
  udpFailed: 'home.claude.udpFailed',
  pageUnavailable: 'home.claude.pageUnavailable',
  timeout: 'home.claude.timeout',
  launchFailed: 'home.claude.launchFailed',
  checkFailed: 'home.claude.checkFailed',
  claudeMissing: 'home.claude.claudeMissing',
  checkInProgress: 'home.claude.checking',
} as const

export const ClaudeLaunchCard = () => {
  const { t } = useTranslation()
  const [searchParams, setSearchParams] = useSearchParams()
  const handledLaunchRef = useRef(false)
  const [checking, setChecking] = useState(false)
  const [passed, setPassed] = useState(false)
  const [failure, setFailure] = useState<keyof typeof failureMessages>()

  const launch = useLockFn(async () => {
    setChecking(true)
    setPassed(false)
    setFailure(undefined)
    try {
      await mutate(launchClaude, {
        id: 'launch-claude',
        errorNotice: false,
      })
      setPassed(true)
    } catch (error) {
      setFailure(
        typeof error === 'string' && Object.hasOwn(failureMessages, error)
          ? (error as keyof typeof failureMessages)
          : 'checkFailed',
      )
    } finally {
      setChecking(false)
    }
  })

  useEffect(() => {
    if (searchParams.get('launch') !== 'claude') {
      handledLaunchRef.current = false
      return
    }
    if (handledLaunchRef.current) return
    handledLaunchRef.current = true

    const nextParams = new URLSearchParams(searchParams)
    nextParams.delete('launch')
    setSearchParams(nextParams, { replace: true })
    void launch()
  }, [launch, searchParams, setSearchParams])

  return (
    <EnhancedCard
      title="Claude"
      icon={
        <Box
          component="img"
          src={claudeIcon}
          alt=""
          sx={{ width: 42, height: 42 }}
        />
      }
      iconColor="warning"
      action={
        <Button
          size="small"
          variant="contained"
          loading={checking}
          onClick={launch}
        >
          {t('home.claude.open')}
        </Button>
      }
    >
      <Stack spacing={1} aria-live="polite" aria-busy={checking}>
        <Typography variant="body2" color="text.secondary">
          {t(checking ? 'home.claude.checking' : 'home.claude.description')}
        </Typography>
        {failure && (
          <Alert severity="error">{t(failureMessages[failure])}</Alert>
        )}
        {passed && <Alert severity="success">{t('home.claude.passed')}</Alert>}
        {failure && (
          <Button
            size="small"
            sx={{ alignSelf: 'flex-start' }}
            onClick={() =>
              void openExternalUrl('https://ip.net.coffee/claude/')
            }
          >
            {t('home.claude.checkPage')}
          </Button>
        )}
      </Stack>
    </EnhancedCard>
  )
}
